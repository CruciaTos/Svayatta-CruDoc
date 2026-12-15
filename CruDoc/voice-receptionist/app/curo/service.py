"""
One Curo turn, end to end, and the confirm step for proposed changes.

    chat:    directory (as the user) → mask the message → graph → show names
    confirm: the user pressed Confirm → curoData book/cancel as the user,
             without the model; recorded in the conversation (masked)

What lives here, in this process's memory only and for a limited time: the
clinic directory per user (names, to recognise and display them), the vault
of values the user typed, and pending confirmations. The conversation the
graph keeps is masked text. Nothing here is written to disk or logged.
"""
import asyncio
import hashlib
import re
import time
import uuid
from collections import defaultdict, deque
from dataclasses import dataclass, field
from datetime import datetime
from zoneinfo import ZoneInfo

from langgraph.checkpoint.memory import InMemorySaver

from app.core.logging import get_logger
from app.curo.auth import CuroUser
from app.curo.data import CuroData, CuroDataError
from google.genai import types

from app.curo.graph import TurnDeps, build_graph, calls_of, dump, load, model_text, user_text
from app.curo.llm import CuroModel, ModelUnavailable
from app.curo.privacy import Directory, Redactor, Vault
from langgraph.types import Command

from app.curo.tools import PendingAction, ToolRunner, clean_screen, sanitize_client_tools, unredact_args

logger = get_logger(component="curo")

_IST = ZoneInfo("Asia/Kolkata")
CLINIC_ID = re.compile(r"^[A-Za-z0-9_-]{1,128}$")
CONVERSATION_ID = re.compile(r"^[A-Za-z0-9_-]{8,64}$")
MAX_MESSAGE_CHARS = 2000
BUSY = "Curo's AI is busy right now. Please try again in a moment."
SLOW = "Curo is taking too long to answer right now. Please try again."
# Under the app's own 60 s limit, so the person gets this message, not a timeout.
TURN_TIMEOUT_SECONDS = 50


class CuroError(Exception):
    def __init__(self, status: int, message: str):
        super().__init__(message)
        self.status = status
        self.message = message


@dataclass
class ShownAction:
    id: str
    kind: str
    summary: str


@dataclass
class ChatReply:
    conversation_id: str
    reply: str
    refused: bool = False
    actions: list[ShownAction] = field(default_factory=list)
    # Calls the phone must run before Curo can answer: [{call_id, name, args}].
    client_calls: list[dict] = field(default_factory=list)


@dataclass
class _Paused:
    """A turn waiting on the phone's tool results."""
    call_ids: list[str]
    client_tools: dict
    screen: str


def _who(uid: str) -> str:
    """A stable, non-reversible tag for logs."""
    return hashlib.sha256(uid.encode()).hexdigest()[:12]


def _now_line() -> str:
    now = datetime.now(_IST)
    return now.strftime("%A %Y-%m-%d, %H:%M (India)")


class CuroService:
    def __init__(
        self,
        *,
        data: CuroData,
        model: CuroModel,
        messages_per_minute: int = 20,
        directory_ttl: float = 600,
        conversation_ttl: float = 4 * 3600,
    ):
        self.data = data
        self.model = model
        self.messages_per_minute = messages_per_minute
        self.directory_ttl = directory_ttl
        self.conversation_ttl = conversation_ttl
        self.checkpointer = InMemorySaver()
        self.graph = build_graph(self.checkpointer)
        self._directories: dict[tuple[str, str], tuple[Directory, float]] = {}
        self._vaults: dict[str, Vault] = {}
        self._last_used: dict[str, float] = {}
        self._actions: dict[str, PendingAction] = {}
        self._hits: dict[str, deque] = defaultdict(deque)
        self._paused: dict[str, _Paused] = {}

    # ------------------------------------------------------------ helpers

    @staticmethod
    def thread_id(user: CuroUser, clinic_id: str, conversation_id: str) -> str:
        # The uid comes from the verified token, so one person's thread can
        # never be named by another.
        return f"{user.uid}:{clinic_id}:{conversation_id}"

    def _check_ids(self, clinic_id: str, conversation_id: str | None) -> str:
        if not CLINIC_ID.match(clinic_id or ""):
            raise CuroError(400, "Unknown clinic.")
        if conversation_id is None:
            return uuid.uuid4().hex
        if not CONVERSATION_ID.match(conversation_id):
            raise CuroError(400, "Unknown conversation.")
        return conversation_id

    def _rate_limit(self, user: CuroUser) -> None:
        now = time.time()
        hits = self._hits[user.uid]
        while hits and now - hits[0] > 60:
            hits.popleft()
        if len(hits) >= self.messages_per_minute:
            raise CuroError(429, "That's a lot of messages at once. Wait a moment and try again.")
        hits.append(now)

    async def _directory(self, user: CuroUser, clinic_id: str) -> Directory:
        key = (user.uid, clinic_id)
        cached = self._directories.get(key)
        if cached and cached[1] > time.time():
            return cached[0]
        try:
            raw = await self.data.call(user, clinic_id, "directory")
        except CuroDataError as exc:
            # Also the first permission check: not a member, no `ai`
            # permission, or no ai_assistant in the plan.
            status = {"PERMISSION_DENIED": 403, "UNAUTHENTICATED": 401}.get(exc.code, 502)
            raise CuroError(status, exc.explanation) from None
        directory = Directory.from_curo(raw)
        self._directories[key] = (directory, time.time() + self.directory_ttl)
        return directory

    def _cleanup(self) -> None:
        now = time.time()
        for thread, at in list(self._last_used.items()):
            if now - at > self.conversation_ttl:
                self._forget(thread)
        for key, (_, expires) in list(self._directories.items()):
            if expires < now:
                del self._directories[key]
        for aid, action in list(self._actions.items()):
            if action.expired or action.used:
                del self._actions[aid]

    def _forget(self, thread: str) -> None:
        self.checkpointer.delete_thread(thread)
        self._vaults.pop(thread, None)
        self._last_used.pop(thread, None)
        self._paused.pop(thread, None)
        for aid, action in list(self._actions.items()):
            if action.thread_id == thread:
                del self._actions[aid]

    def _shown(self, redactor: Redactor, actions: list[PendingAction]) -> list[ShownAction]:
        return [ShownAction(a.id, a.op, redactor.render(a.summary)) for a in actions]

    # ------------------------------------------------------------ chat

    async def chat(
        self, user: CuroUser, clinic_id: str, conversation_id: str | None, message: str,
        client_tools: object = None, screen: object = None,
    ) -> ChatReply:
        conversation_id = self._check_ids(clinic_id, conversation_id)
        message = (message or "").strip()
        if not message:
            raise CuroError(400, "Type a message.")
        if len(message) > MAX_MESSAGE_CHARS:
            raise CuroError(413, "That message is too long. Keep it under 2000 characters.")
        self._rate_limit(user)
        self._cleanup()
        thread = self.thread_id(user, clinic_id, conversation_id)
        if thread in self._paused:
            # A new message while the phone still owed results: the old turn is
            # abandoned, so start the thread over rather than leave it paused.
            self._forget(thread)
        tools = sanitize_client_tools(client_tools)
        return await self._run(
            user, clinic_id, conversation_id, tools, clean_screen(screen),
            lambda redactor: {"messages": [user_text(redactor.redact(message))]},
        )

    async def tool_results(
        self, user: CuroUser, clinic_id: str, conversation_id: str, results: list[dict],
    ) -> ChatReply:
        conversation_id = self._check_ids(clinic_id, conversation_id)
        thread = self.thread_id(user, clinic_id, conversation_id)
        paused = self._paused.get(thread)
        given = sorted(str(r.get("call_id")) for r in results if isinstance(r, dict))
        if paused is None or given != sorted(paused.call_ids):
            raise CuroError(409, "Those results don't match what Curo asked for.")
        self._rate_limit(user)
        del self._paused[thread]
        clean = [
            {"call_id": str(r.get("call_id")), "ok": bool(r.get("ok")),
             "result": r.get("result"), "error": r.get("error")}
            for r in results if isinstance(r, dict)
        ]
        return await self._run(
            user, clinic_id, conversation_id, paused.client_tools, paused.screen,
            lambda redactor: Command(resume=clean),
        )

    async def _run(self, user, clinic_id, conversation_id, client_tools, screen, make_input) -> ChatReply:
        started = time.time()
        thread = self.thread_id(user, clinic_id, conversation_id)
        directory = await self._directory(user, clinic_id)
        vault = self._vaults.setdefault(thread, Vault())
        redactor = Redactor(directory, vault)
        runner = ToolRunner(
            data=self.data, user=user, clinic_id=clinic_id, redactor=redactor,
            actions=self._actions, thread_id=thread,
        )
        deps = TurnDeps(
            model=self.model, runner=runner, redactor=redactor, today=_now_line(),
            client_tools=client_tools, screen=screen,
        )
        config = {"configurable": {"thread_id": thread}}
        try:
            result = await asyncio.wait_for(
                self.graph.ainvoke(make_input(redactor), config, context=deps),
                timeout=TURN_TIMEOUT_SECONDS,
            )
        except (ModelUnavailable, asyncio.TimeoutError) as exc:
            text = BUSY if isinstance(exc, ModelUnavailable) else SLOW
            self._paused.pop(thread, None)
            await self._close_turn(config, text)
            self._last_used[thread] = time.time()
            logger.warning("curo_unanswered", who=_who(user.uid), conversation=conversation_id[:8],
                           reason=type(exc).__name__)
            raise CuroError(503 if text == BUSY else 504, text) from None
        self._last_used[thread] = time.time()

        interrupts = result.get("__interrupt__") or []
        calls = []
        for it in interrupts:
            value = getattr(it, "value", None) or {}
            calls.extend(value.get("client_calls") or [])
        logger.info(
            "curo_turn",
            who=_who(user.uid),
            conversation=conversation_id[:8],
            topic=result.get("topic"),
            effort=result.get("effort"),
            refused=bool(result.get("refused")),
            tools=runner.used,
            client_calls=[c.get("name") for c in calls],
            proposed=len(runner.proposed),
            ms=int((time.time() - started) * 1000),
        )
        if calls:
            self._paused[thread] = _Paused(
                call_ids=[str(c["call_id"]) for c in calls], client_tools=client_tools, screen=screen,
            )
            return ChatReply(
                conversation_id=conversation_id,
                reply="",
                actions=self._shown(redactor, runner.proposed),
                client_calls=[
                    {"call_id": c["call_id"], "name": c["name"], "args": unredact_args(redactor, c.get("args") or {})}
                    for c in calls
                ],
            )
        return ChatReply(
            conversation_id=conversation_id,
            reply=redactor.render(result.get("reply") or ""),
            refused=bool(result.get("refused")),
            actions=self._shown(redactor, runner.proposed),
        )

    async def _close_turn(self, config: dict, text: str) -> None:
        """Ends a turn that was cut short, so the stored conversation stays
        valid: a tool call left without its result gets a 'skipped' one."""
        state = await self.graph.aget_state(config)
        stored = state.values.get("messages") or []
        updates = []
        if stored:
            pending = calls_of(load(stored[-1]))
            if pending:
                updates.append(dump(types.Content(role="user", parts=[
                    types.Part(function_response=types.FunctionResponse(id=c.id, name=c.name, response={"skipped": True}))
                    for c in pending
                ])))
        updates.append(model_text(text))
        await self.graph.aupdate_state(config, {"messages": updates})

    # ------------------------------------------------------------ confirm

    def _own_action(self, user: CuroUser, clinic_id: str, conversation_id: str, action_id: str) -> PendingAction:
        conversation_id = self._check_ids(clinic_id, conversation_id)
        action = self._actions.get(action_id or "")
        # Someone else's, gone, used or stale all read the same: nothing to do.
        if (not action or action.used or action.expired or
                action.thread_id != self.thread_id(user, clinic_id, conversation_id)):
            raise CuroError(404, "That request has expired. Ask again.")
        return action

    async def confirm(self, user: CuroUser, clinic_id: str, conversation_id: str, action_id: str) -> ChatReply:
        action = self._own_action(user, clinic_id, conversation_id, action_id)
        thread = action.thread_id
        directory = await self._directory(user, clinic_id)
        redactor = Redactor(directory, self._vaults.setdefault(thread, Vault()))
        # The confirmation's id makes the write idempotent in CruDoc, so a
        # Confirm pressed again after a dropped connection books once.
        args = {**action.args, "requestId": action.id} if action.op == "book" else action.args
        try:
            result = await self.data.call(user, clinic_id, action.op, args)
        except CuroDataError as exc:
            if exc.code == "UNAVAILABLE":
                raise CuroError(503, "CruDoc couldn't be reached. Press Confirm again.") from None
            action.used = True
            outcome = f"Couldn't {'book' if action.op == 'book' else 'cancel'} that: {exc.explanation}"
        else:
            action.used = True
            outcome = self._outcome(action.op, result)
        # The conversation remembers it, so "move it to 5 pm" works next.
        await self.graph.aupdate_state(
            {"configurable": {"thread_id": thread}},
            {"messages": [user_text("(I pressed Confirm.)"), model_text(outcome)]},
        )
        self._last_used[thread] = time.time()
        logger.info("curo_confirm", who=_who(user.uid), op=action.op, ok=not outcome.startswith("Couldn't"))
        return ChatReply(conversation_id=conversation_id, reply=redactor.render(outcome))

    @staticmethod
    def _outcome(op: str, r: dict) -> str:
        when = f"{r.get('weekday', '')} {r.get('date', '')} at {r.get('time', '')}".strip()
        if op == "book":
            if r.get("outcome") == "already_booked":
                return f"That booking was already made (appointment {r.get('appointment_id')})."
            return (
                f"Booked [[patient:{r.get('patient_uid')}]] with [[doctor:{r.get('doctor_uid')}]] "
                f"on {when} (appointment {r.get('appointment_id')})."
            )
        if r.get("outcome") == "cancelled":
            return f"Cancelled the appointment on {when}."
        return "That appointment was already cancelled."

    def dismiss(self, user: CuroUser, clinic_id: str, conversation_id: str, action_id: str) -> None:
        action = self._own_action(user, clinic_id, conversation_id, action_id)
        action.used = True

    def reset(self, user: CuroUser, clinic_id: str, conversation_id: str) -> None:
        conversation_id = self._check_ids(clinic_id, conversation_id)
        self._forget(self.thread_id(user, clinic_id, conversation_id))

"""
Curo's HTTP API, for the CruDoc app. Every route needs the user's Firebase
ID token (`Authorization: Bearer …`).

    POST   /api/curo/chat                          {clinic_id, conversation_id?, message, client_tools?, screen?}
    POST   /api/curo/conversations/{id}/tool_results {clinic_id, results: [{call_id, ok, result?, error?}]}
    POST   /api/curo/actions/{action_id}/confirm   {clinic_id, conversation_id}
    POST   /api/curo/actions/{action_id}/dismiss   {clinic_id, conversation_id}
    DELETE /api/curo/conversations/{conversation_id}?clinic_id=…
"""
from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import BaseModel, Field

from app.core.config import get_settings
from app.curo.auth import CuroUser, current_user
from app.curo.data import CuroData
from app.curo.llm import GeminiModel
from app.curo.privacy import PrivacyViolation
from app.curo.service import ChatReply, CuroError, CuroService

router = APIRouter(prefix="/api/curo", tags=["curo"])

_service: CuroService | None = None


def get_service() -> CuroService:
    global _service
    if _service is None:
        s = get_settings()
        demo = s.curo_demo_data and s.app_env == "development"
        if not ((s.curo_functions_url or demo) and (s.google_api_key or s.api_gateway_url) and s.firebase_project_id):
            raise HTTPException(503, "Curo isn't set up on this server yet.")
        if demo:
            from app.curo.demo import DemoData
        _service = CuroService(
            data=DemoData() if demo else CuroData(s.curo_functions_url),
            model=GeminiModel(
                s.google_api_key,
                s.curo_model or s.gemini_model,
                gateway_url=s.api_gateway_url,
                gateway_audience=s.api_gateway_audience,
            ),
            messages_per_minute=s.curo_messages_per_minute,
        )
    return _service


class ChatIn(BaseModel):
    clinic_id: str = Field(min_length=1, max_length=128)
    conversation_id: str | None = Field(default=None, max_length=64)
    message: str = Field(min_length=1, max_length=4000)
    # The app's tools this person may use here (AiTool.toManifest), and the screen.
    client_tools: list[dict] | None = Field(default=None, max_length=500)
    screen: str | None = Field(default=None, max_length=80)


class ToolResultIn(BaseModel):
    call_id: str = Field(min_length=1, max_length=80)
    ok: bool
    result: dict | list | str | int | float | bool | None = None
    error: str | None = Field(default=None, max_length=1000)


class ToolResultsIn(BaseModel):
    clinic_id: str = Field(min_length=1, max_length=128)
    results: list[ToolResultIn] = Field(min_length=1, max_length=8)


class ClientCallOut(BaseModel):
    call_id: str
    name: str
    args: dict


class ActionIn(BaseModel):
    clinic_id: str = Field(min_length=1, max_length=128)
    conversation_id: str = Field(min_length=8, max_length=64)


class ActionOut(BaseModel):
    id: str
    kind: str
    summary: str


class ChatOut(BaseModel):
    conversation_id: str
    reply: str
    refused: bool
    actions: list[ActionOut]
    client_calls: list[ClientCallOut] = []


def _out(reply: ChatReply) -> ChatOut:
    return ChatOut(
        conversation_id=reply.conversation_id,
        reply=reply.reply,
        refused=reply.refused,
        actions=[ActionOut(id=a.id, kind=a.kind, summary=a.summary) for a in reply.actions],
        client_calls=[ClientCallOut(**c) for c in reply.client_calls],
    )


async def _guarded(coro):
    try:
        return await coro
    except CuroError as exc:
        raise HTTPException(exc.status, exc.message) from None
    except PrivacyViolation:
        # Never expected: every message is masked first. Refuse rather than send.
        raise HTTPException(500, "Curo couldn't send that safely. Rephrase without names or numbers.") from None


@router.post("/chat", response_model=ChatOut)
async def chat(body: ChatIn, user: CuroUser = Depends(current_user), service: CuroService = Depends(get_service)):
    return _out(await _guarded(service.chat(
        user, body.clinic_id, body.conversation_id, body.message, body.client_tools, body.screen,
    )))


@router.post("/conversations/{conversation_id}/tool_results", response_model=ChatOut)
async def tool_results(
    conversation_id: str, body: ToolResultsIn,
    user: CuroUser = Depends(current_user), service: CuroService = Depends(get_service),
):
    results = [r.model_dump() for r in body.results]
    return _out(await _guarded(service.tool_results(user, body.clinic_id, conversation_id, results)))


@router.post("/actions/{action_id}/confirm", response_model=ChatOut)
async def confirm(
    action_id: str, body: ActionIn,
    user: CuroUser = Depends(current_user), service: CuroService = Depends(get_service),
):
    return _out(await _guarded(service.confirm(user, body.clinic_id, body.conversation_id, action_id)))


@router.post("/actions/{action_id}/dismiss", status_code=204)
async def dismiss(
    action_id: str, body: ActionIn,
    user: CuroUser = Depends(current_user), service: CuroService = Depends(get_service),
):
    try:
        service.dismiss(user, body.clinic_id, body.conversation_id, action_id)
    except CuroError as exc:
        raise HTTPException(exc.status, exc.message) from None


@router.delete("/conversations/{conversation_id}", status_code=204)
async def reset(
    conversation_id: str, clinic_id: str = Query(min_length=1, max_length=128),
    user: CuroUser = Depends(current_user), service: CuroService = Depends(get_service),
):
    try:
        service.reset(user, clinic_id, conversation_id)
    except CuroError as exc:
        raise HTTPException(exc.status, exc.message) from None

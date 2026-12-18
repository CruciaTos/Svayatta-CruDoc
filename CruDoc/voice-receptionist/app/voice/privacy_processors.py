"""
Pipecat wrappers around the per-call privacy layer (app/voice/privacy.py).
All decisions live in that module; these classes only move text through it.

Where they sit in a call's pipeline:

    transport.input -> stt -> fallback -> PrivacyMaskProcessor -> user aggregator
        -> PrivacyContextGuard -> llm -> PrivacyRestoreProcessor -> tts -> ...

  * PrivacyMaskProcessor    caller transcript -> markers, before the LLM sees it.
  * PrivacyContextGuard     re-masks the context just before each LLM call. The
                            assistant aggregator (end of the pipeline) records
                            what was spoken, i.e. the restored real names.
  * PrivacyRestoreProcessor markers -> real values in the LLM's streamed text,
                            so the TTS speaks them. It also re-masks the
                            context frames the assistant aggregator pushes
                            UPSTREAM after a tool call, which reach the LLM
                            without passing the guard.

The clinic greeting is a TTSSpeakFrame that never goes through the LLM; it is
not a TextFrame from the LLM, so it passes through untouched.
"""
from pipecat.frames.frames import (
    InterimTranscriptionFrame,
    InterruptionFrame,
    LLMContextFrame,
    LLMFullResponseEndFrame,
    LLMFullResponseStartFrame,
    LLMTextFrame,
    TranscriptionFrame,
)
from pipecat.processors.frame_processor import FrameDirection, FrameProcessor

from app.voice.privacy import CallPrivacy


def _scrub_context_frame(privacy: CallPrivacy, frame) -> None:
    context = getattr(frame, "context", None)
    get = getattr(context, "get_messages", None)
    if get is not None:
        privacy.scrub_messages(get())  # the live list: edited in place


class PrivacyMaskProcessor(FrameProcessor):
    def __init__(self, privacy: CallPrivacy):
        super().__init__()
        self._privacy = privacy

    async def process_frame(self, frame, direction: FrameDirection):
        await super().process_frame(frame, direction)
        if direction == FrameDirection.DOWNSTREAM:
            if isinstance(frame, TranscriptionFrame):
                frame.text = self._privacy.mask_user_turn(frame.text)
            elif isinstance(frame, InterimTranscriptionFrame):
                frame.text = self._privacy.mask(frame.text)
        await self.push_frame(frame, direction)


class PrivacyContextGuard(FrameProcessor):
    def __init__(self, privacy: CallPrivacy):
        super().__init__()
        self._privacy = privacy

    async def process_frame(self, frame, direction: FrameDirection):
        await super().process_frame(frame, direction)
        if isinstance(frame, LLMContextFrame):
            _scrub_context_frame(self._privacy, frame)
        await self.push_frame(frame, direction)


class PrivacyRestoreProcessor(FrameProcessor):
    def __init__(self, privacy: CallPrivacy):
        super().__init__()
        self._privacy = privacy
        self._restorer = privacy.new_stream_restorer()
        self._raw: list[str] = []

    async def process_frame(self, frame, direction: FrameDirection):
        await super().process_frame(frame, direction)

        if direction == FrameDirection.UPSTREAM:
            if isinstance(frame, LLMContextFrame):
                _scrub_context_frame(self._privacy, frame)
            await self.push_frame(frame, direction)
            return

        if isinstance(frame, LLMFullResponseStartFrame):
            self._restorer.discard()
            self._raw = []
        elif isinstance(frame, LLMTextFrame):
            self._raw.append(frame.text or "")
            frame.text = self._restorer.feed(frame.text)
            if not frame.text:
                return  # all of it is a marker still being streamed
        elif isinstance(frame, LLMFullResponseEndFrame):
            tail = self._restorer.flush()
            if tail:
                await self.push_frame(LLMTextFrame(text=tail), direction)
            self._privacy.note_assistant_text("".join(self._raw))
            self._raw = []
        elif isinstance(frame, InterruptionFrame):
            self._restorer.discard()
            self._raw = []

        await self.push_frame(frame, direction)


def build_privacy_processors(privacy: CallPrivacy):
    """The three processors for one call, sharing that call's vault."""
    return PrivacyMaskProcessor(privacy), PrivacyContextGuard(privacy), PrivacyRestoreProcessor(privacy)

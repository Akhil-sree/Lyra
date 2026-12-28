"""Request/response schemas. Pydantic validation is the first gate."""
from typing import Literal

from pydantic import BaseModel, Field


class ChatMessage(BaseModel):
    role: Literal["user", "assistant", "system"]
    content: str = Field(min_length=1, max_length=4000)


class ChatRequest(BaseModel):
    messages: list[ChatMessage] = Field(min_length=1, max_length=50)
    model: str | None = Field(default=None, max_length=200)
    # MODE A (BYOK): per-request user key. Used once, never logged/stored.
    user_api_key: str | None = Field(default=None, max_length=2000)
    temperature: float = Field(default=0.9, ge=0.0, le=2.0)
    max_tokens: int = Field(default=256, ge=1, le=1024)


class ChatResponse(BaseModel):
    reply: str
    model: str
    request_id: str


class TtsRequest(BaseModel):
    text: str = Field(min_length=1, max_length=2000)
    voice: str | None = Field(default=None, max_length=200)
    language: str | None = Field(default=None, max_length=16)
    response_format: str = Field(default="wav", max_length=16)


class TtsStatusResponse(BaseModel):
    mode: str
    available: bool
    formats: list[str]
    request_id: str


class ErrorDetail(BaseModel):
    code: str
    message: str


class ErrorResponse(BaseModel):
    error: ErrorDetail
    request_id: str


class CorrectionParseRequest(BaseModel):
    reply: str = Field(min_length=1, max_length=4000)


class CorrectionParseResponse(BaseModel):
    found: bool
    original: str | None = None
    corrected: str | None = None
    category: str | None = None
    explanation: str | None = None
    confidence: float | None = None


class VocabReviewRequest(BaseModel):
    ease: float = Field(default=2.5, ge=1.3, le=3.0)
    repetitions: int = Field(default=0, ge=0, le=100)
    interval_days: int = Field(default=0, ge=0, le=365)
    grade: int = Field(ge=0, le=5)


class VocabReviewResponse(BaseModel):
    ease: float
    repetitions: int
    interval_days: int
    status: str


class SessionStat(BaseModel):
    user_words: int = Field(ge=0, le=100000)
    corrections: int = Field(default=0, ge=0, le=100000)
    utterances: int = Field(default=0, ge=0, le=100000)


class AnalyticsRequest(BaseModel):
    sessions: list[SessionStat] = Field(min_length=1, max_length=500)


class AnalyticsResponse(BaseModel):
    sessions: int
    words: int
    corrections: int
    utterances: int
    errors_per_100: float | None

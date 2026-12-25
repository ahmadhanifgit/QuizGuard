from .attempts import lifespan, router as attempt_router
from typing import Literal

from fastapi import FastAPI, Request
from fastapi.exceptions import RequestValidationError
from starlette.exceptions import HTTPException
from sqlalchemy.exc import SQLAlchemyError

from .workspaces import router
from .limits import WorkspaceLimits, error
from pydantic import BaseModel

app = FastAPI(lifespan=lifespan, title="QuizGuard AI", version="0.1.0")


class Health(BaseModel):
    status: Literal["ok"] = "ok"


@app.get("/health")
@app.get("/api/v1/health")
async def health() -> Health:
    return Health()

app.include_router(router)
limits = WorkspaceLimits()
app.middleware("http")(limits)


@app.exception_handler(HTTPException)
async def http_error(request: Request, exc: HTTPException):
    code = exc.detail if exc.status_code in (401, 403) else {
        409: "lecture_in_use", 422: "invalid_request", 413: "body_too_large", 404: "not_found", 405: "method_not_allowed"
    }.get(exc.status_code, "request_failed")
    return error(exc.status_code, code, exc.headers)


@app.exception_handler(RequestValidationError)
async def invalid_request(request: Request, exc: RequestValidationError):
    return error(422, "invalid_request")


@app.exception_handler(SQLAlchemyError)
async def database_error(request: Request, exc: SQLAlchemyError):
    return error(503, "database_unavailable")

from .library import router as library_router
from .lectures import router as lectures_router

app.include_router(library_router)
app.include_router(lectures_router)

from .quizzes import router as quiz_router
app.include_router(quiz_router)
from .rooms import router as room_router
app.include_router(room_router)
from .lobby import router as lobby_router
app.include_router(lobby_router)
from .topics import router as topics_router
app.include_router(topics_router)

app.include_router(attempt_router)

from .grading import router as grading_router
app.include_router(grading_router)

import os
from time import monotonic

from fastapi import Request
from fastapi.responses import JSONResponse


def error(status, code, headers=None):
    return JSONResponse({"error": {"code": code}}, status_code=status, headers=headers)


class WorkspaceLimits:
    """Single-process, fixed one-minute windows for the private demo."""

    def __init__(self):
        self.max_bytes = int(os.getenv("MAX_BODY_BYTES", "1024"))
        self.create = int(os.getenv("WORKSPACE_CREATIONS_PER_MINUTE", "20"))
        self.read = int(os.getenv("WORKSPACE_READS_PER_MINUTE", "120"))
        self.counts = {}
        self.window = -1

    def allowed(self, host, creating, limit=None):
        window = int(monotonic() // 60)
        if window != self.window:
            self.counts.clear()
            self.window = window
        key = (host, creating)
        self.counts[key] = self.counts.get(key, 0) + 1
        return self.counts[key] <= (limit or (self.create if creating else self.read))

    async def __call__(self, request: Request, call_next):
        path = request.url.path.rstrip("/")
        if path.startswith("/api/v1/lectures/") and path.endswith("/topics"):
            host = request.client.host if request.client else "unknown"
            if request.method == "POST" and not self.allowed(host, "topics", 6):
                return error(429, "rate_limited", {"Retry-After": "60"})
            response = await call_next(request)
            response.headers["Cache-Control"] = "no-store"
            return response
        if request.url.path.rstrip("/") == "/api/v1/rooms/join":
            host = request.client.host if request.client else "unknown"
            if not self.allowed(host, "join", 120):
                return error(429, "rate_limited", {"Retry-After": "60"})
        if request.url.path.startswith("/api/v1/teacher-workspaces"):
            host = request.client.host if request.client else "unknown"
            if not self.allowed(host, request.method == "POST"):
                return error(429, "rate_limited", {"Retry-After": "60"})
            size = 0
            async for chunk in request.stream():
                size += len(chunk)
                if size > self.max_bytes:
                    return error(413, "body_too_large")
            if size or request.query_params:
                return error(422, "invalid_request")
        response = await call_next(request)
        if request.url.path.startswith(("/api/v1/quizzes", "/api/v1/rooms", "/api/v1/participant", "/api/v1/teacher/")):
            response.headers["Cache-Control"] = "no-store"
        return response

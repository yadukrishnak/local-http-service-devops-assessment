"""Local HTTP service.

Two endpoints only, on purpose. The point of this service is not what it
computes, it is that it is easy to run and hard to break.
"""

import logging
import os

from fastapi import FastAPI, Request
from fastapi.responses import JSONResponse

SERVICE_NAME = "local-http-service"
VERSION = "1.0.0"
ENVIRONMENT = os.getenv("APP_ENV", "local")

logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s %(levelname)s %(name)s %(message)s",
)
log = logging.getLogger(SERVICE_NAME)

app = FastAPI(
    title=SERVICE_NAME,
    version=VERSION,
    description="A tiny HTTP service used to demonstrate local container operations.",
)


@app.get("/health", tags=["ops"])
def health() -> dict:
    """Liveness and readiness in one.

    This service has no database and no downstream dependency, so there is
    nothing to check beyond "the process is up and the event loop answers".
    Returning a hardcoded body here is honest. If this service later grew a
    dependency, this is where that check would go, and the body would change
    to report each dependency separately.
    """
    return {"status": "healthy", "service": SERVICE_NAME}


@app.get("/", tags=["info"])
def root() -> dict:
    """Basic identity of the running build."""
    return {
        "message": "Local HTTP service is running",
        "version": VERSION,
        "environment": ENVIRONMENT,
    }


@app.exception_handler(404)
def not_found_handler(request: Request, exc) -> JSONResponse:
    """Return JSON for unknown paths instead of FastAPI's default shape.

    A client that only ever parses JSON should not have to special-case our
    error responses.
    """
    log.info("404 for path %s", request.url.path)
    return JSONResponse(
        status_code=404,
        content={
            "error": "not_found",
            "detail": f"No route for {request.url.path}",
            "service": SERVICE_NAME,
        },
    )


@app.exception_handler(Exception)
def unhandled_handler(request: Request, exc: Exception) -> JSONResponse:
    """Never leak a stack trace to the caller.

    The trace goes to the container log, where an operator can find it. The
    caller gets a stable, boring shape.
    """
    log.exception("Unhandled error on %s", request.url.path)
    return JSONResponse(
        status_code=500,
        content={"error": "internal_error", "service": SERVICE_NAME},
    )

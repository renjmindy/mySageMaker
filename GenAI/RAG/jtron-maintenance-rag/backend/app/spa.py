"""Serve the built frontend (Vite `dist`) from the same origin as the API."""
from pathlib import Path

from fastapi import FastAPI
from starlette.exceptions import HTTPException
from starlette.responses import Response
from starlette.staticfiles import StaticFiles
from starlette.types import Scope

STATIC_DIR = Path(__file__).resolve().parent.parent / "static"

# Unknown URLs below these stay real 404s instead of returning index.html.
_NO_FALLBACK = {"auth", "sessions", "healthz", "docs", "redoc", "openapi.json", "assets"}


class SpaStaticFiles(StaticFiles):
    async def get_response(self, path: str, scope: Scope) -> Response:
        first = scope["path"].lstrip("/").split("/", 1)[0]
        try:
            response = await super().get_response(path, scope)
        except HTTPException as exc:
            if exc.status_code != 404 or first in _NO_FALLBACK:
                raise
            # Client-side route such as /login or /s/<id>
            response = await super().get_response("index.html", scope)
        if first == "assets":
            # File names contain a content hash, so they never change.
            response.headers["Cache-Control"] = "public, max-age=31536000, immutable"
        else:
            response.headers["Cache-Control"] = "no-cache"
        response.headers["X-Content-Type-Options"] = "nosniff"
        return response


def mount_spa(app: FastAPI) -> None:
    """Call last: a mount at "/" matches everything the API routes did not."""
    if (STATIC_DIR / "index.html").is_file():
        app.mount("/", SpaStaticFiles(directory=STATIC_DIR, html=True), name="spa")

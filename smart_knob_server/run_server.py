"""Baota command-line entrypoint: python run_server.py."""
from pathlib import Path
import os
import sys


def main() -> None:
    if sys.version_info < (3, 11):
        raise SystemExit("Use the project's Python 3.11+ virtual environment.")
    os.chdir(Path(__file__).resolve().parent)
    from app.config import settings
    import uvicorn

    if settings.enable_test_access and (len(settings.api_access_token) < 16 or not settings.api_access_token.isascii()):
        raise SystemExit("Set API_ACCESS_TOKEN to 16+ ASCII characters in .env first.")
    if not settings.admin_secret or settings.admin_secret in {"aurora-admin-2026", "change-me-in-production"}:
        raise SystemExit("Set a unique ADMIN_SECRET in .env first.")
    if not settings.llm_enabled:
        raise SystemExit("Fill DASHSCOPE_API_KEY in .env first.")
    # One worker: the SQLite database and in-memory preview cache belong to this instance.
    uvicorn.run("app.main:app", host=settings.host, port=settings.port, workers=1)


if __name__ == "__main__":
    main()

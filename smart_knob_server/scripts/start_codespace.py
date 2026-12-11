"""Start the temporary test API inside GitHub Codespaces."""
from __future__ import annotations

import os
from pathlib import Path
import secrets
import subprocess
import sys
import urllib.request


def main() -> None:
    if not os.getenv("CODESPACES"):
        raise SystemExit("This startup script is only for GitHub Codespaces.")
    if not (os.getenv("DASHSCOPE_API_KEY") or os.getenv("LLM_API_KEY")):
        raise SystemExit("Add DASHSCOPE_API_KEY in Codespaces secrets and restart this Codespace.")
    token = os.getenv("API_ACCESS_TOKEN", "")
    if len(token) < 16 or not token.isascii():
        raise SystemExit("Set API_ACCESS_TOKEN (16+ characters) in Codespaces secrets, then restart.")
    server = Path(__file__).resolve().parents[1]
    data = server / "data"
    data.mkdir(exist_ok=True)
    environment = os.environ.copy()
    environment.setdefault("ADMIN_SECRET", secrets.token_urlsafe(32))
    environment.setdefault("DB_PATH", str(data / "cloud_test.db"))
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
    try:
        with opener.open("http://127.0.0.1:8000/health", timeout=2) as response:
            if response.status == 200:
                print("Server already running.")
                return
    except OSError:
        pass
    with (data / "codespace.log").open("ab") as log:
        subprocess.Popen(
            [sys.executable, "-m", "uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000"],
            cwd=server, env=environment, stdout=log, stderr=log, start_new_session=True,
        )
    name = environment.get("CODESPACE_NAME", "your-codespace")
    domain = environment.get("GITHUB_CODESPACES_PORT_FORWARDING_DOMAIN", "app.github.dev")
    print(f"App server URL: https://{name}-8000.{domain}")
    print("Set port 8000 visibility to Public in the PORTS panel. Keep its internal protocol HTTP.")
    print("Enter this URL and API_ACCESS_TOKEN in the App Device page. Health check path: /health")


if __name__ == "__main__":
    main()

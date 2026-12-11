"""Run once inside the Baota project virtual environment: python prepare_server.py."""
from getpass import getpass
from pathlib import Path
import secrets
import sys


def main() -> None:
    if sys.version_info < (3, 11):
        raise SystemExit("Please choose Python 3.11 or newer in Baota.")
    directory = Path(__file__).resolve().parent
    env = directory / ".env"
    if env.exists():
        raise SystemExit(".env already exists; edit it in Baota Files. Existing settings were kept.")
    key = getpass("Bailian API Key (hidden input): ").strip()
    if not key.startswith("sk-") or not key.isascii() or any(c.isspace() for c in key):
        raise SystemExit("Invalid key: input one non-empty API key, without spaces or line breaks.")
    token = secrets.token_urlsafe(24)
    admin = secrets.token_urlsafe(32)
    lines = (directory / "deploy" / "baota.env.example").read_text(encoding="utf-8").splitlines()
    values = {"DASHSCOPE_API_KEY": key, "API_ACCESS_TOKEN": token, "ADMIN_SECRET": admin}
    configured = "\n".join(f"{line.split('=', 1)[0]}={values[line.split('=', 1)[0]]}"
                            if line.split('=', 1)[0] in values else line for line in lines) + "\n"
    with env.open("x", encoding="utf-8") as handle:
        handle.write(configured)
    env.chmod(0o600)
    for name in ("data", "firmware"):
        (directory / name).mkdir(exist_ok=True)
    print("Server configuration ready. Keep .env private.")
    print("Customers bind automatically; factory-enroll each unit with provision_device.py.")
    print("Start command: python run_server.py")
    print("Health check: http://127.0.0.1:8000/health")


if __name__ == "__main__":
    main()

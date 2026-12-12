from __future__ import annotations

import os
import re
from urllib.parse import urlsplit
from dataclasses import dataclass
from pathlib import Path

BASE_DIR = Path(__file__).resolve().parent.parent


def _load_dotenv() -> None:
    env_file = BASE_DIR / ".env"
    if not env_file.exists():
        return
    for raw in env_file.read_text(encoding="utf-8").splitlines():
        line = raw.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        k, v = line.split("=", 1)
        os.environ.setdefault(k.strip(), v.strip().strip('"').strip("'"))


_load_dotenv()


def _optional_bool(name: str) -> bool | None:
    raw = os.getenv(name, "").strip().lower()
    if not raw:
        return None
    if raw not in {"true", "false", "1", "0"}:
        raise ValueError(f"{name} must be true or false")
    return raw in {"true", "1"}


def _llm_api_key() -> str:
    return os.getenv("LLM_API_KEY", "").strip() or os.getenv("DASHSCOPE_API_KEY", "").strip()


@dataclass(frozen=True)
class Settings:
    host: str = os.getenv("APP_HOST", "0.0.0.0")
    port: int = int(os.getenv("APP_PORT", "8000"))
    db_path: str = os.getenv("DB_PATH", str(BASE_DIR / "data" / "smart_knob.db"))
    firmware_dir: str = os.getenv("FIRMWARE_DIR", str(BASE_DIR / "firmware"))
    admin_secret: str = os.getenv("ADMIN_SECRET", "aurora-admin-2026")
    api_access_token: str = os.getenv("API_ACCESS_TOKEN", "").strip()
    enable_test_access: bool = _optional_bool("ENABLE_TEST_ACCESS") is True

    llm_base_url: str = os.getenv("LLM_BASE_URL", "https://api.deepseek.com/v1")
    llm_api_key: str = _llm_api_key()
    llm_model: str = os.getenv("LLM_MODEL", "deepseek-chat")
    hardware_stream: bool = _optional_bool("HARDWARE_STREAM") is not False
    hardware_model: str = os.getenv("HARDWARE_LLM_MODEL", "").strip()

    llm_timeout_sec: float = float(os.getenv("LLM_TIMEOUT_SEC", "60"))
    llm_stream: bool = _optional_bool("LLM_STREAM") is not False
    llm_enable_thinking: bool | None = _optional_bool("LLM_ENABLE_THINKING")
    llm_max_tokens: int = int(os.getenv("LLM_MAX_TOKENS", "2048"))

    tts_model: str = os.getenv("TTS_MODEL", "qwen-audio-3.1-tts-flash")
    tts_url: str = os.getenv("TTS_URL", "")
    tts_timeout_sec: float = float(os.getenv("TTS_TIMEOUT_SEC", "30"))
    asr_model: str = os.getenv("ASR_MODEL", "qwen-audio-3.1-asr-flash")
    asr_url: str = os.getenv("ASR_URL", "").strip()
    asr_timeout_sec: float = float(os.getenv("ASR_TIMEOUT_SEC", "20"))
    voice_vad_rms: int = int(os.getenv("VOICE_VAD_RMS", "300"))

    @property
    def beijing_workspace(self) -> bool:
        base = urlsplit(self.llm_base_url)
        return base.scheme == "https" and bool(re.fullmatch(
            r"ws-[a-z0-9-]+[.]cn-beijing[.]maas[.]aliyuncs[.]com", base.hostname or ""))

    @property
    def voice_model(self) -> str:
        if self.hardware_model:
            return self.hardware_model
        if self.beijing_workspace and self.llm_model == "qwen4-max":
            return "qwen3.8-flash"
        return self.llm_model

    @property
    def asr_api_key(self) -> str:
        return os.getenv("ASR_API_KEY", "").strip() or self.llm_api_key

    @property
    def tts_api_key(self) -> str:
        return os.getenv("TTS_API_KEY", "").strip() or self.llm_api_key

    memory_window_turns: int = int(os.getenv("MEMORY_WINDOW_TURNS", "8"))
    default_free_days: int = int(os.getenv("DEFAULT_FREE_DAYS", "365"))
    default_today_limit: int = int(os.getenv("DEFAULT_TODAY_LIMIT", "100"))
    default_month_limit: int = int(os.getenv("DEFAULT_MONTH_LIMIT", "2000"))

    @property
    def llm_enabled(self) -> bool:
        return bool(self.llm_api_key.strip())


settings = Settings()

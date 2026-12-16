import os
from pathlib import Path


def load_backend_env() -> None:
    # Check project root (.env) and local core directory (.env)
    env_path = Path(__file__).resolve().parents[1] / ".env"
    if not env_path.exists():
        env_path = Path(__file__).resolve().parent / ".env"

    try:
        from dotenv import load_dotenv
    except ImportError:
        _load_env_file(env_path)
        return

    load_dotenv(dotenv_path=env_path, override=False)


def first_env(*names: str) -> str:
    for name in names:
        value = os.environ.get(name, "").strip()
        if value:
            return value
    return ""


def _load_env_file(env_path: Path) -> None:
    if not env_path.exists():
        return

    for raw_line in env_path.read_text(encoding="utf-8").splitlines():
        line = raw_line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue

        name, value = line.split("=", 1)
        name = name.strip()
        if not name or name in os.environ:
            continue

        os.environ[name] = value.strip().strip('"').strip("'")

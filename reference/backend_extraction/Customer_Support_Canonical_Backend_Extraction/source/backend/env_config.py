"""Compatibility shim: env_config moved to core.config."""
from core.config import first_env, load_backend_env

__all__ = ["first_env", "load_backend_env"]

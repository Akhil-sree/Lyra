import os
import sys

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

import pytest
from fastapi.testclient import TestClient

from app.main import create_app


@pytest.fixture()
def client(monkeypatch):
    monkeypatch.setenv("ENV", "development")
    monkeypatch.setenv("CORS_ORIGINS", "*")
    monkeypatch.setenv("OPENROUTER_API_KEY", "test-server-key")
    monkeypatch.setenv("OPENROUTER_MODEL", "test-model")
    import app.config as cfg
    monkeypatch.setattr(cfg.settings, "openrouter_api_key", "test-server-key")
    monkeypatch.setattr(cfg.settings, "openrouter_model", "test-model")
    return TestClient(create_app())

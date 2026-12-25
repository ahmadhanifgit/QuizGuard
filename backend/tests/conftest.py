from uuid import uuid4

import pytest
from alembic import command
from alembic.config import Config
from fastapi.testclient import TestClient
from sqlalchemy import create_engine, inspect
from sqlalchemy.orm import Session

from app.database import database_url, session

engine = create_engine(database_url("quizguard"), hide_parameters=True)
from app.main import app, limits


@pytest.fixture(scope="session")
def migrated():
    name = "quizguard_test_" + uuid4().hex
    test_engine = create_engine(database_url(name), hide_parameters=True)
    with engine.connect().execution_options(isolation_level="AUTOCOMMIT") as admin:
        admin.exec_driver_sql(f"CREATE DATABASE {name}")
        try:
            with test_engine.connect() as connection:
                assert not inspect(connection).get_table_names()
                connection.rollback()
                cfg = Config("alembic.ini")
                cfg.attributes["connection"] = connection
                command.upgrade(cfg, "head")
                assert "teacher_workspaces" in inspect(connection).get_table_names()
            yield test_engine
        finally:
            test_engine.dispose()
            admin.exec_driver_sql(f"DROP DATABASE {name}")


@pytest.fixture
def client(migrated):
    def test_session():
        with Session(migrated, expire_on_commit=False) as db:
            yield db

    limits.counts.clear()
    app.dependency_overrides[session] = test_session
    try:
        with TestClient(app) as http:
            yield http
    finally:
        app.dependency_overrides.pop(session)
        limits.counts.clear()


@pytest.fixture
def fake_provider():
    """Test-only callable. No SDK, network access, credentials or prompt logging."""
    def respond(_prompt: str) -> dict[str, str]:
        return {"fixture": "synthetic-response"}

    return respond

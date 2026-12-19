import os
from datetime import datetime
from pathlib import Path
from uuid import UUID, uuid4

from dotenv import load_dotenv
from sqlalchemy import DateTime, String, URL, create_engine, func
from sqlalchemy.orm import DeclarativeBase, Mapped, mapped_column, Session

load_dotenv(Path(__file__).resolve().parents[1] / ".env")


class Base(DeclarativeBase):
    pass


class Workspace(Base):
    __tablename__ = "teacher_workspaces"

    id: Mapped[UUID] = mapped_column(primary_key=True, default=uuid4)
    token_hash: Mapped[str] = mapped_column(String(64), unique=True)
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), server_default=func.now()
    )


def database_url(database="quizguard"):
    return URL.create(
        "postgresql+psycopg", username="quizguard",
        password=os.environ.get("POSTGRES_PASSWORD"), host="127.0.0.1",
        port=55432, database=database,
    )


engine = create_engine(database_url(), pool_pre_ping=True, hide_parameters=True)


def session():
    with Session(engine, expire_on_commit=False) as db:
        yield db

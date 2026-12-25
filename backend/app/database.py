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


def database_url(database=None):
    # Explicit database names belong to local disposable test databases.
    if database is None and os.getenv("QUIZGUARD_DB") == "supabase":
        fields = ("HOST", "PORT", "NAME", "USER", "PASSWORD")
        settings = {key: os.environ["SUPABASE_DB_" + key] for key in fields}
        if not all(settings.values()):
            raise ValueError("Incomplete Supabase database settings")
        return URL.create(
            "postgresql+psycopg", username=settings["USER"],
            password=settings["PASSWORD"], host=settings["HOST"],
            port=int(settings["PORT"]), database=settings["NAME"],
            query={"sslmode": "require", "connect_timeout": "10"},
        )
    return URL.create(
        "postgresql+psycopg", username="quizguard",
        password=os.environ.get("POSTGRES_PASSWORD"), host="127.0.0.1",
        port=55432, database=database or "quizguard",
    )


engine = create_engine(database_url(), pool_pre_ping=True, hide_parameters=True)


CLOUD = os.getenv("QUIZGUARD_DB") == "supabase"
if CLOUD:
    from sqlalchemy import event

    @event.listens_for(engine, "connect")
    def private_schema(connection, _):
        connection.autocommit = True
        try:
            with connection.cursor() as cursor:
                cursor.execute("SET search_path TO quizguard")
        finally:
            connection.autocommit = False


def session():
    with Session(engine, expire_on_commit=False) as db:
        yield db

from sqlalchemy import ForeignKey, JSON


class LectureDocument(Base):
    __tablename__ = "lecture_documents"

    id: Mapped[UUID] = mapped_column(primary_key=True, default=uuid4)
    workspace_id: Mapped[UUID] = mapped_column(ForeignKey("teacher_workspaces.id"), index=True)
    filename: Mapped[str]
    format: Mapped[str]
    size_bytes: Mapped[int]
    storage_ref: Mapped[str | None]
    status: Mapped[str]
    error: Mapped[str | None]
    segments: Mapped[list] = mapped_column(JSON)
    created_at: Mapped[datetime] = mapped_column(DateTime(timezone=True), server_default=func.now())


class LectureSelection(Base):
    __tablename__ = "lecture_selection"

    workspace_id: Mapped[UUID] = mapped_column(ForeignKey("teacher_workspaces.id"), primary_key=True)
    position: Mapped[int] = mapped_column(primary_key=True)
    document_id: Mapped[UUID] = mapped_column(
        ForeignKey("lecture_documents.id", ondelete="RESTRICT"), unique=True
    )

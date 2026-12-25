from pathlib import Path
import os
import sys

os.chdir(Path(__file__).resolve().parent)
os.environ["QUIZGUARD_DB"] = "supabase"

from alembic import command
from alembic.config import Config
from sqlalchemy.exc import SQLAlchemyError
from app.database import engine
from app.students import public


def start():
    if public.get("SUPABASE_URL") != os.environ.get("SUPABASE_URL") or not public.get("SUPABASE_PUBLISHABLE_KEY"):
        sys.exit("Check the project URLs and the Flutter publishable key.")
    try:
        with engine.connect() as connection:
            connection.exec_driver_sql("SELECT 1")
        print("Connected to Supabase. Applying QuizGuard migrations.")
        command.upgrade(Config("alembic.ini"), "head")
    except SQLAlchemyError as exc:
        reason = str(exc).lower()
        if "resolve" in reason or "getaddrinfo" in reason:
            sys.exit("DNS lookup failed. Check the pooler host and network.")
        if "password authentication" in reason:
            sys.exit("Database authentication failed. Check the pooler username and password.")
        sys.exit("Supabase setup failed. Check database access and migration permissions.")
    print("Schema ready.")
    import uvicorn
    uvicorn.run("app.main:app", host="127.0.0.1", port=8012, access_log=False, proxy_headers=False)


if __name__ == "__main__":
    start()

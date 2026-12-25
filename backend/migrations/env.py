from alembic import context
from app.database import Base, engine, CLOUD


def migrate(connection):
    context.configure(connection=connection, target_metadata=Base.metadata)
    with context.begin_transaction():
        context.run_migrations()


provided = context.config.attributes.get("connection")
if provided is None:
    with engine.begin() as connection:
        if CLOUD:
            connection.exec_driver_sql("CREATE SCHEMA IF NOT EXISTS quizguard")
            connection.exec_driver_sql("REVOKE ALL ON SCHEMA quizguard FROM PUBLIC, anon, authenticated")
            if connection.exec_driver_sql("SELECT current_schema()").scalar() != "quizguard":
                raise RuntimeError("Private schema unavailable")
        migrate(connection)
else:
    migrate(provided)

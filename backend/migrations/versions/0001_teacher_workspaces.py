"""Anonymous teacher workspaces."""
from alembic import op
import sqlalchemy as sa

revision = "0001_teacher_workspaces"
down_revision = None


def upgrade():
    op.create_table(
        "teacher_workspaces",
        sa.Column("id", sa.Uuid(), primary_key=True),
        sa.Column("token_hash", sa.String(64), nullable=False, unique=True),
        sa.Column("created_at", sa.DateTime(timezone=True),
                  server_default=sa.func.now(), nullable=False),
    )


def downgrade():
    op.drop_table("teacher_workspaces")

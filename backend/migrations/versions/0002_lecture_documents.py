"""Private teacher lecture documents."""
from alembic import op
import sqlalchemy as sa

revision = "0002_lecture_documents"
down_revision = "0001_teacher_workspaces"


def upgrade():
    op.create_table(
        "lecture_documents",
        sa.Column("id", sa.Uuid(), primary_key=True),
        sa.Column("workspace_id", sa.Uuid(), sa.ForeignKey("teacher_workspaces.id"),
                  nullable=False, index=True),
        sa.Column("filename", sa.String(), nullable=False),
        sa.Column("format", sa.String(), nullable=False),
        sa.Column("size_bytes", sa.Integer(), nullable=False),
        sa.Column("storage_ref", sa.String()),
        sa.Column("status", sa.String(), nullable=False),
        sa.Column("error", sa.String()),
        sa.Column("segments", sa.JSON(), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), server_default=sa.func.now(),
                  nullable=False),
    )


def downgrade():
    op.drop_table("lecture_documents")

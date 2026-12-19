"""Ordered material selection for the next quiz."""
from alembic import op
import sqlalchemy as sa

revision = "0003_lecture_selection"
down_revision = "0002_lecture_documents"


def upgrade():
    op.create_table(
        "lecture_selection",
        sa.Column("workspace_id", sa.Uuid(), sa.ForeignKey("teacher_workspaces.id"),
                  primary_key=True),
        sa.Column("position", sa.Integer(), primary_key=True),
        sa.Column("document_id", sa.Uuid(),
                  sa.ForeignKey("lecture_documents.id", ondelete="RESTRICT"),
                  unique=True, nullable=False),
    )


def downgrade():
    op.drop_table("lecture_selection")

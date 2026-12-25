from alembic import op

revision = "0014_late_join"
down_revision = "0013_review"


def upgrade():
    op.execute("ALTER TABLE quiz_rooms ADD COLUMN allow_late_join boolean NOT NULL DEFAULT false")


def downgrade():
    op.execute("ALTER TABLE quiz_rooms DROP COLUMN allow_late_join")

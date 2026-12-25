from alembic import op

revision = "0013_review"
down_revision = "0012_grading"


def upgrade():
    op.execute("ALTER TABLE results ADD COLUMN reviewed_at timestamptz")


def downgrade():
    op.execute("ALTER TABLE results DROP COLUMN reviewed_at")

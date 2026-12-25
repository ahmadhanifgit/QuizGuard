from alembic import op

revision = "0006_lobby"
down_revision = "0005_rooms"


def upgrade():
    op.execute("""
        ALTER TABLE quiz_rooms
          ADD COLUMN start_at timestamptz,
          ADD COLUMN deadline_at timestamptz,
          ADD COLUMN closed_at timestamptz;
    """)


def downgrade():
    op.execute("""
        ALTER TABLE quiz_rooms DROP COLUMN start_at,
          DROP COLUMN deadline_at, DROP COLUMN closed_at;
    """)

from alembic import op

revision = "0011_integrity"
down_revision = "0010_attempts"


def upgrade():
    op.execute("""
    ALTER TABLE quiz_rooms ADD COLUMN integrity_mode text NOT NULL DEFAULT 'Standard'
      CHECK(integrity_mode IN ('Relaxed','Standard','Strict')),
      ADD COLUMN grace_seconds integer CHECK(grace_seconds BETWEEN 60 AND 3600);
    CREATE TABLE violations (
        attempt_id uuid REFERENCES attempts, event_id uuid NOT NULL,
        kind text NOT NULL CHECK(kind='BACKGROUND'),
        recorded_at timestamptz NOT NULL,
        decision text NOT NULL CHECK(decision IN ('RECORDED','WARNING','SUBMITTED')),
        PRIMARY KEY(attempt_id,event_id)
    );
    """)


def downgrade():
    op.execute("""
    DROP TABLE violations;
    ALTER TABLE quiz_rooms DROP COLUMN integrity_mode, DROP COLUMN grace_seconds;
    """)

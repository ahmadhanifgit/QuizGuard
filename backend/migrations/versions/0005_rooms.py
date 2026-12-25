from alembic import op

revision = "0005_rooms"
down_revision = "0004_quizzes"


def upgrade():
    op.execute("""
    CREATE TABLE quiz_rooms (
        id uuid PRIMARY KEY,
        assessment_id uuid NOT NULL REFERENCES quizzes(assessment_id),
        workspace_id uuid NOT NULL REFERENCES teacher_workspaces,
        code text UNIQUE NOT NULL,
        status text NOT NULL DEFAULT 'WAITING' CHECK(status IN ('WAITING','ACTIVE','CLOSED')),
        participant_limit integer NOT NULL DEFAULT 40 CHECK(participant_limit > 0),
        created_at timestamptz NOT NULL DEFAULT now(),
        expires_at timestamptz NOT NULL DEFAULT now() + interval '24 hours'
    );
    CREATE TABLE participants (
        id uuid PRIMARY KEY,
        room_id uuid NOT NULL REFERENCES quiz_rooms,
        display_name text NOT NULL,
        roll text NOT NULL,
        normalized_roll text NOT NULL,
        token_hash text UNIQUE NOT NULL,
        joined_at timestamptz NOT NULL DEFAULT clock_timestamp(),
        last_seen_at timestamptz NOT NULL DEFAULT clock_timestamp(),
        UNIQUE(room_id, normalized_roll)
    );
    """)


def downgrade():
    op.execute("DROP TABLE participants; DROP TABLE quiz_rooms;")

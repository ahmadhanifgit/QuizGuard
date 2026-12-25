from alembic import op

revision = "0010_attempts"
down_revision = "0009_students"


def upgrade():
    op.execute("""
    ALTER TABLE quiz_rooms ADD COLUMN shuffle_questions boolean NOT NULL DEFAULT false,
        ADD COLUMN shuffle_options boolean NOT NULL DEFAULT false;
    ALTER TABLE question_options ADD COLUMN id uuid NOT NULL DEFAULT gen_random_uuid(),
        ADD UNIQUE(question_id,id);
    CREATE TABLE attempts (
        id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
        participant_id uuid UNIQUE NOT NULL REFERENCES participants,
        room_id uuid NOT NULL REFERENCES quiz_rooms,
        start_at timestamptz NOT NULL, deadline_at timestamptz NOT NULL,
        questions jsonb NOT NULL,
        status text NOT NULL DEFAULT 'IN_PROGRESS',
        submitted_at timestamptz, submit_reason text,
        CHECK ((status='IN_PROGRESS' AND submitted_at IS NULL AND submit_reason IS NULL)
            OR (status='SUBMITTED' AND submitted_at IS NOT NULL AND submit_reason IS NOT NULL))
    );
    CREATE INDEX active_attempts ON attempts(room_id) WHERE status='IN_PROGRESS';
    CREATE TABLE student_answers (
        attempt_id uuid REFERENCES attempts, question_id uuid REFERENCES questions,
        option_id uuid, answer_text text, review boolean NOT NULL,
        revision integer NOT NULL, saved_at timestamptz NOT NULL,
        PRIMARY KEY(attempt_id,question_id),
        FOREIGN KEY(question_id,option_id) REFERENCES question_options(question_id,id),
        CHECK (option_id IS NULL OR answer_text IS NULL)
    );
    """)


def downgrade():
    op.execute("""
    DROP TABLE student_answers, attempts;
    ALTER TABLE question_options DROP COLUMN id;
    ALTER TABLE quiz_rooms DROP COLUMN shuffle_questions, DROP COLUMN shuffle_options;
    """)

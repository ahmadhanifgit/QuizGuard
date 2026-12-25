from alembic import op

revision = "0012_grading"
down_revision = "0011_integrity"


def upgrade():
    op.execute("""
    ALTER TABLE quiz_rooms ADD COLUMN grading_policy text
        CHECK(grading_policy IN ('Lenient','Normal','Strict')),
        ADD COLUMN policy_version integer NOT NULL DEFAULT 0;
    CREATE TABLE results (
        attempt_id uuid PRIMARY KEY REFERENCES attempts,
        feedback text NOT NULL DEFAULT '',
        approved_at timestamptz,
        published_at timestamptz,
        version integer NOT NULL DEFAULT 1,
        CHECK(published_at IS NULL OR approved_at IS NOT NULL)
    );
    CREATE TABLE grades (
        attempt_id uuid REFERENCES results, question_id uuid REFERENCES questions,
        marks numeric(10,2), maximum integer NOT NULL CHECK(maximum>0),
        method text NOT NULL CHECK(method IN ('MCQ','MANUAL','AI','BLANK','PENDING')),
        feedback text NOT NULL DEFAULT '', criteria jsonb, needs_review boolean NOT NULL DEFAULT false,
        policy_version integer, updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
        PRIMARY KEY(attempt_id,question_id),
        CHECK(marks BETWEEN 0 AND maximum), CHECK((marks IS NULL)=(method='PENDING'))
    );
    CREATE TABLE grading_operations (
        attempt_id uuid REFERENCES results, operation_id uuid,
        created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
        status text NOT NULL DEFAULT 'RUNNING', PRIMARY KEY(attempt_id,operation_id)
    );
    CREATE FUNCTION initialize_grades() RETURNS trigger LANGUAGE plpgsql AS $$
    BEGIN
        INSERT INTO results(attempt_id) VALUES(NEW.id) ON CONFLICT DO NOTHING;
        INSERT INTO grades(attempt_id,question_id,maximum,method,marks)
        SELECT NEW.id,q.id,(q.data->>'marks')::integer,
            CASE WHEN q.data->>'kind'='MCQ' THEN 'MCQ' ELSE 'PENDING' END,
            CASE WHEN q.data->>'kind'='MCQ' THEN
                CASE WHEN o.is_correct THEN (q.data->>'marks')::integer ELSE 0 END END
        FROM quiz_rooms r JOIN quizzes z USING(assessment_id)
        JOIN questions q ON q.quiz_id=z.id
        LEFT JOIN student_answers s ON s.attempt_id=NEW.id AND s.question_id=q.id
        LEFT JOIN question_options o ON o.question_id=q.id AND o.id=s.option_id
        WHERE r.id=NEW.room_id ON CONFLICT DO NOTHING;
        RETURN NEW;
    END $$;
    CREATE TRIGGER submitted_grades AFTER INSERT OR UPDATE OF status ON attempts
        FOR EACH ROW WHEN (NEW.status='SUBMITTED') EXECUTE FUNCTION initialize_grades();
    UPDATE attempts SET status=status WHERE status='SUBMITTED';
    """)


def downgrade():
    op.execute("""
    DROP TRIGGER submitted_grades ON attempts;
    DROP FUNCTION initialize_grades();
    DROP TABLE grading_operations, grades, results;
    ALTER TABLE quiz_rooms DROP COLUMN grading_policy, DROP COLUMN policy_version;
    """)

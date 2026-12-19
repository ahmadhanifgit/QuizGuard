from alembic import op

revision = "0004_quizzes"
down_revision = "0003_lecture_selection"


def upgrade():
    op.execute("""
    CREATE TABLE quizzes (
      id uuid PRIMARY KEY, workspace_id uuid NOT NULL REFERENCES teacher_workspaces,
      config jsonb NOT NULL, status text NOT NULL DEFAULT 'DRAFT',
      version integer NOT NULL DEFAULT 1, assessment_id uuid UNIQUE,
      created_at timestamptz NOT NULL DEFAULT now());
    CREATE TABLE quiz_sources (
      quiz_id uuid REFERENCES quizzes, document_id uuid REFERENCES lecture_documents ON DELETE RESTRICT,
      snapshot jsonb NOT NULL, PRIMARY KEY(quiz_id, document_id));
    CREATE TABLE questions (
      id uuid PRIMARY KEY, quiz_id uuid NOT NULL REFERENCES quizzes,
      position integer NOT NULL, data jsonb NOT NULL, UNIQUE(quiz_id, position));
    CREATE TABLE question_options (
      question_id uuid REFERENCES questions ON DELETE CASCADE, position integer,
      label text NOT NULL, is_correct boolean NOT NULL, PRIMARY KEY(question_id, position));
    CREATE TABLE grading_rubrics (
      question_id uuid REFERENCES questions ON DELETE CASCADE, position integer,
      criterion text NOT NULL, points integer NOT NULL CHECK(points>0),
      PRIMARY KEY(question_id, position));
    CREATE TABLE quiz_operations (
      quiz_id uuid REFERENCES quizzes, operation_id uuid, model text NOT NULL,
      prompt_version integer NOT NULL, status text NOT NULL, issues jsonb, generated integer DEFAULT 0,
      created_at timestamptz NOT NULL DEFAULT now(), PRIMARY KEY(quiz_id, operation_id));
    """)


def downgrade():
    op.execute("DROP TABLE quiz_operations, grading_rubrics, question_options, questions, quiz_sources, quizzes")

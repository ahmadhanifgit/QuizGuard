from alembic import op

revision = "0008_question_operations"
down_revision = "0007_topics"


def upgrade():
    op.execute("ALTER TABLE quiz_operations ADD COLUMN request jsonb")
    op.execute("ALTER TABLE quizzes ADD COLUMN selected_topic_ids uuid[]")


def downgrade():
    op.execute("ALTER TABLE quizzes DROP COLUMN selected_topic_ids")
    op.execute("ALTER TABLE quiz_operations DROP COLUMN request")

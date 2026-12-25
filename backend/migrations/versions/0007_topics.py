from alembic import op

revision = "0007_topics"
down_revision = "0006_lobby"


def upgrade():
    op.execute("""
        CREATE TABLE lecture_topics (
            id uuid PRIMARY KEY,
            document_id uuid NOT NULL REFERENCES lecture_documents ON DELETE CASCADE,
            position integer NOT NULL,
            title text NOT NULL,
            source_ids uuid[] NOT NULL CHECK(cardinality(source_ids) > 0),
            included boolean NOT NULL DEFAULT true,
            UNIQUE(document_id, position)
        )
    """)


def downgrade():
    op.execute("DROP TABLE lecture_topics")

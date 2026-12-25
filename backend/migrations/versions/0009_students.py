from alembic import op

revision = "0009_students"
down_revision = "0008_question_operations"


def upgrade():
    op.execute("""CREATE TABLE student_profiles (
        id uuid PRIMARY KEY,
        display_name text NOT NULL,
        roll text NOT NULL,
        created_at timestamptz NOT NULL DEFAULT now()
    )""")
    op.execute("""ALTER TABLE participants
        ADD COLUMN student_id uuid REFERENCES student_profiles(id),
        ADD CONSTRAINT one_student_per_room UNIQUE(room_id, student_id)""")


def downgrade():
    op.execute("ALTER TABLE participants DROP COLUMN student_id")
    op.execute("DROP TABLE student_profiles")

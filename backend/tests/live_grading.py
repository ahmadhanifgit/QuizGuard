"""Explicit opt-in smoke test using only a fixed synthetic item."""
from app.grading import propose


def test_synthetic_grade():
    q = dict(stem="What are the two components of velocity?",
             model_answer="Speed and direction.",
             rubric=[dict(criterion="Identifies speed or magnitude",points=1),
                     dict(criterion="Identifies direction",points=1)],
             answer="The magnitude of motion and its direction.")
    score, result = propose(q,"Normal")
    print("Synthetic reference 2/2, provider returned", score, "flagged", result.needs_review)
    assert score == 2

"""Run explicitly. Sends synthetic lecture and one synthetic response to Gemini."""
from test_rehearsal import exercise


def test_live_rehearsal(client, caplog):
    exercise(client, caplog)

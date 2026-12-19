def test_fake_provider_is_deterministic_and_isolated(fake_provider):
    first = fake_provider("synthetic input")
    first.clear()
    assert fake_provider("another input") == {"fixture": "synthetic-response"}

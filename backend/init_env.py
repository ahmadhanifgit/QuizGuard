from pathlib import Path
from secrets import token_hex

root = Path(__file__).parent
with (root / ".env").open("x", encoding="ascii") as output:
    output.write((root / ".env.example").read_text().replace(
        "POSTGRES_PASSWORD=", "POSTGRES_PASSWORD=" + token_hex(32), 1
    ))

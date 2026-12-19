"""Exercise a local running server without displaying or saving credentials."""
from http.client import HTTPConnection
import json

path = "/api/v1/teacher-workspaces"


def call(method, url, expected, token=None):
    headers = {"Authorization": "Bearer " + token} if token else {}
    conn = HTTPConnection("127.0.0.1", 8012, timeout=8)
    try:
        conn.request(method, url, headers=headers)
        response = conn.getresponse()
        if response.status != expected:
            raise RuntimeError(f"Expected {expected}, received {response.status}")
        print(method, response.status)
        return json.load(response)
    finally:
        conn.close()


if __name__ == "__main__":
    first = call("POST", path, 201)
    second = call("POST", path, 201)
    for owner, other in ((first, second), (second, first)):
        url = path + "/" + owner["id"]
        call("GET", url, 200, owner["management_token"])
        call("GET", url, 401)
        call("GET", url, 403, other["management_token"])

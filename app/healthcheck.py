"""Health probe used by Docker's HEALTHCHECK.

Why a Python script instead of curl: the runtime image is python:3.12-slim,
which ships no curl and no wget. Installing curl just to probe ourselves adds
packages, and therefore CVE surface, to a production image. Python is already
there, so we use it.

Exit code 0 means healthy. Anything else means unhealthy.
"""

import sys
import urllib.request

URL = "http://127.0.0.1:8000/health"
TIMEOUT_SECONDS = 3


def main() -> int:
    try:
        with urllib.request.urlopen(URL, timeout=TIMEOUT_SECONDS) as response:
            if response.status != 200:
                print(f"unhealthy: status {response.status}", file=sys.stderr)
                return 1
            body = response.read().decode("utf-8")
            if '"healthy"' not in body:
                print(f"unhealthy: unexpected body {body}", file=sys.stderr)
                return 1
            return 0
    except Exception as exc:  # noqa: BLE001 - any failure here means unhealthy
        print(f"unhealthy: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())

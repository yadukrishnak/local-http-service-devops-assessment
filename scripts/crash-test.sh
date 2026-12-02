#!/usr/bin/env bash
#
# Prove the "it comes back by itself" claim instead of asserting it.
#
# ---------------------------------------------------------------------------
# What a real crash is, and what it is not
# ---------------------------------------------------------------------------
# The obvious way to test this is `docker kill <container>`. That is wrong,
# and we found out the hard way: Docker treats `docker kill` and `docker stop`
# as an operator deciding to stop the container. The restart policy is
# deliberately skipped, RestartCount stays at 0, and the container sits in
# "exited". Docker is right to behave that way. If an engineer stops a
# container by hand, it should stay stopped.
#
# A real crash is the application process dying on its own, inside the
# container, with nobody having asked for it. So that is what we simulate:
# we find the uvicorn process inside the container and send it SIGKILL from
# inside. SIGKILL cannot be caught, so uvicorn gets no chance to exit tidily.
# PID 1 (tini) then has no child left, exits, the container dies, and the
# restart policy does its job.
#
# Note we kill uvicorn, not PID 1. The kernel ignores SIGKILL sent to PID 1
# of a namespace from inside that same namespace, so killing PID 1 from here
# would silently do nothing.
#
# Proof that it really restarted, rather than never stopping:
#   - RestartCount goes up by one
#   - StartedAt moves forward
#   - the host-side PID changes
# Any one of those alone could be argued with. All three together cannot.
# ---------------------------------------------------------------------------

set -uo pipefail

CONTAINER="local-http-service"
URL="${BASE_URL:-http://localhost:8000}/health"

say() { printf '\n== %s\n' "$1"; }

say "1. The service before the crash"
if ! curl -fsS "$URL"; then
  echo "Service is not up. Run 'make up' first."
  exit 1
fi
echo

before_started=$(docker inspect --format='{{.State.StartedAt}}' "$CONTAINER")
before_restarts=$(docker inspect --format='{{.RestartCount}}' "$CONTAINER")
before_pid=$(docker inspect --format='{{.State.Pid}}' "$CONTAINER")
printf 'StartedAt    : %s\n' "$before_started"
printf 'RestartCount : %s\n' "$before_restarts"
printf 'host PID     : %s\n' "$before_pid"

say "2. Finding the uvicorn process inside the container"
app_pid=$(docker exec "$CONTAINER" python -c "
import os
for p in sorted(os.listdir('/proc'), key=lambda x: int(x) if x.isdigit() else 0):
    if not p.isdigit():
        continue
    try:
        cmd = open('/proc/%s/cmdline' % p, 'rb').read().replace(b'\0', b' ').decode()
    except OSError:
        continue
    if 'uvicorn' in cmd and p != '1':
        print(p)
        break
" 2>/dev/null | tr -d '\r')

if [ -z "${app_pid:-}" ]; then
  echo "Could not find the uvicorn process inside the container."
  exit 1
fi
echo "uvicorn is PID $app_pid inside the container (PID 1 is tini)"

say "3. Sending SIGKILL to the application process"
# This exec dies along with the container, so its exit code tells us nothing.
docker exec "$CONTAINER" python -c \
  "import os, signal; os.kill($app_pid, signal.SIGKILL)" >/dev/null 2>&1 || true
echo "SIGKILL sent to PID $app_pid"

say "4. Waiting for Docker's restart policy to bring it back"
recovered=""
for i in $(seq 1 45); do
  running=$(docker inspect --format='{{.State.Running}}' "$CONTAINER" 2>/dev/null || echo false)
  health=$(docker inspect --format='{{.State.Health.Status}}' "$CONTAINER" 2>/dev/null || echo none)
  restarts=$(docker inspect --format='{{.RestartCount}}' "$CONTAINER" 2>/dev/null || echo 0)
  printf 't+%-3ss running=%-5s health=%-9s restarts=%s\n' "$((i * 2))" "$running" "$health" "$restarts"
  if [ "$running" = "true" ] && [ "$health" = "healthy" ] && [ "$restarts" != "$before_restarts" ]; then
    recovered="yes"
    break
  fi
  sleep 2
done

say "5. The service after the crash"
if ! curl -fsS "$URL"; then
  echo "FAILED: the service did not come back."
  exit 1
fi
echo

after_started=$(docker inspect --format='{{.State.StartedAt}}' "$CONTAINER")
after_restarts=$(docker inspect --format='{{.RestartCount}}' "$CONTAINER")
after_pid=$(docker inspect --format='{{.State.Pid}}' "$CONTAINER")
printf 'StartedAt    : %s\n' "$after_started"
printf 'RestartCount : %s\n' "$after_restarts"
printf 'host PID     : %s\n' "$after_pid"

say "6. Result"
if [ "$recovered" = "yes" ] &&
   [ "$before_started"  != "$after_started" ] &&
   [ "$before_restarts" != "$after_restarts" ] &&
   [ "$before_pid"      != "$after_pid" ]; then
  echo "PASS"
  echo "  The application process was killed without warning."
  echo "  Docker restarted the container on its own."
  echo "  RestartCount : $before_restarts -> $after_restarts"
  echo "  host PID     : $before_pid -> $after_pid"
  echo "  The health endpoint answers again, and Docker reports healthy."
  exit 0
fi

echo "INCONCLUSIVE: the service answers, but the evidence of a real restart is"
echo "incomplete. Compare the numbers above by hand before trusting this."
exit 1

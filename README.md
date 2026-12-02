# local-http-service

A small HTTP service in a container. The service itself is deliberately
boring. The point of this repository is everything around it: it starts with
one command, it tells you whether it is healthy, and it comes back on its own
when it crashes.

Everything runs on a laptop. No cloud account, no card, no external service.

---

## Quick start

```bash
git clone https://github.com/yadukrishnak/local-http-service-devops-assessment.git
cd local-http-service-devops-assessment
docker compose up -d --build
```

Or, if you have GNU make:

```bash
make up
```

`make up` does the same thing and then waits until Docker reports the
container healthy, so when the command returns the service is genuinely
ready. Plain `docker compose up -d --build` returns as soon as the container
has started, which is a second or two earlier.

Then:

```bash
curl http://localhost:8000/health
```

```json
{"status":"healthy","service":"local-http-service"}
```

---

## What it does

Two endpoints.

### `GET /health`

```bash
curl http://localhost:8000/health
```

```json
{"status":"healthy","service":"local-http-service"}
```

Status `200`.

This service has no database and no downstream dependency, so there is
nothing to check beyond "the process is up and the event loop answers". A
hardcoded body is the honest answer here. If the service later grew a
dependency, this is the function where that check would go, and the body
would change to report each dependency separately.

### `GET /`

```bash
curl http://localhost:8000/
```

```json
{"message":"Local HTTP service is running","version":"1.0.0","environment":"local"}
```

Status `200`.

### Anything else

```bash
curl http://localhost:8000/nope
```

```json
{"error":"not_found","detail":"No route for /nope","service":"local-http-service"}
```

Status `404`. Unknown paths and unhandled errors both return JSON, not HTML
and not a stack trace. A client that only parses JSON should not have to
special-case our error responses, and a caller should never see our internals.
The stack trace goes to the container log where an operator can find it.

---

## Architecture

```
  your machine
  ┌──────────────────────────────────────────────────┐
  │                                                  │
  │   curl / browser                                 │
  │        │                                         │
  │        │  http://localhost:8000                  │
  │        ▼                                         │
  │   ┌─── Docker: port 8000 published ───────────┐  │
  │   │                                           │  │
  │   │   container "local-http-service"          │  │
  │   │   ┌─────────────────────────────────────┐ │  │
  │   │   │ PID 1  tini (init: true)            │ │  │
  │   │   │   └── uvicorn  ──►  FastAPI app     │ │  │
  │   │   │                      /health        │ │  │
  │   │   │                      /              │ │  │
  │   │   └─────────────────────────────────────┘ │  │
  │   │                                           │  │
  │   │   runs as uid 10001 (appuser), not root   │  │
  │   │   HEALTHCHECK every 10s ──► /health       │  │
  │   │   restart: unless-stopped                 │  │
  │   └───────────────────────────────────────────┘  │
  │                                                  │
  └──────────────────────────────────────────────────┘
```

One container. No database, no cache, no reverse proxy, no second service.
Every one of those would be a thing that can break, and none of them earn
their place in a service with two endpoints.

### Why these pieces

**Python 3.12 and FastAPI.** Small, with almost no boilerplate between the
route and the JSON. FastAPI gives request validation and an OpenAPI schema at
`/docs` for free, which is a reasonable floor for a service other people will
call.

**Uvicorn, one worker.** An ASGI server that does one job. One worker because
this service holds no state and does no CPU work. Adding workers here would
make the process tree harder to reason about and buy nothing. Under real load
you would scale by running more containers, not more workers inside one.

**tini as PID 1** (`init: true` in compose). PID 1 in a container is
responsible for reaping orphaned child processes. Uvicorn is not written to do
that, so without an init you can slowly collect zombies. tini is about 10 KB
and removes the whole class of problem.

**Non-root user.** The container runs as uid 10001. If something in the app
were ever exploited, the attacker lands as an ordinary user with no write
access to the application directory, not as root.

**Multi-stage build.** The `runtime` stage holds the app and its runtime
dependencies. The `test` stage adds pytest and httpx on top. The image that
ships does not contain the test tooling, so it has a smaller package list and
less to patch. Both stages share base layers, so building the test stage
after the runtime stage is nearly free.

---

## Project structure

```
local-http-service/
├── app/
│   ├── __init__.py
│   ├── main.py              FastAPI app, both endpoints, error handlers
│   └── healthcheck.py       the probe Docker's HEALTHCHECK runs
├── tests/
│   ├── __init__.py
│   └── test_main.py         7 tests
├── scripts/
│   └── crash-test.sh        proves the restart claim, does not assert it
├── evidence/                real captured output from the runs below
├── Dockerfile               runtime stage + test stage
├── docker-compose.yml       one service, health check, restart policy
├── requirements.txt         runtime dependencies, pinned
├── requirements-dev.txt     test dependencies, pinned
├── pytest.ini
├── Makefile                 every operator command in one place
├── .dockerignore
├── .gitignore
└── README.md
```

---

## Prerequisites

| Need | Why | Check |
|---|---|---|
| Docker Engine 20.10+ | runs the container | `docker version` |
| Docker Compose v2 | the `docker compose` subcommand | `docker compose version` |
| curl | calling the endpoints | `curl --version` |
| GNU make (optional) | the `make` shortcuts | `make --version` |

Port **8000** on the host must be free. If it is not, change the left side of
the port mapping in `docker-compose.yml`:

```yaml
ports:
  - "9000:8000"   # host 9000 -> container 8000
```

Nothing else is needed. You do not need Python on your machine: the build,
the service, and the tests all run inside containers.

---

## Commands

```bash
make help
```

| Command | What it does |
|---|---|
| `make up` | build the image, start the service, wait until healthy |
| `make status` | container state, health, and restart count |
| `make verify` | call both endpoints and print the responses |
| `make health` | call `/health` only |
| `make test` | run the 7 tests inside the image's test stage |
| `make logs` | follow the application logs |
| `make crash-test` | kill the app process and show it come back |
| `make restart` | restart the service |
| `make down` | stop and remove the container and network |
| `make clean` | `down`, plus remove this project's images |

Without make, the equivalents are:

```bash
docker compose up -d --build                      # make up
docker compose ps                                 # make status
docker compose logs -f api                        # make logs
docker compose down                               # make down
docker build --target test -t local-http-service:test . \
  && docker run --rm local-http-service:test      # make test
bash scripts/crash-test.sh                        # make crash-test
```

---

## How to tell it is healthy

Three independent ways, in increasing order of how much they prove.

**1. Ask the service.**

```bash
curl http://localhost:8000/health
```

```json
{"status":"healthy","service":"local-http-service"}
```

**2. Ask Docker.** Docker runs the probe itself every 10 seconds and keeps
the verdict. This is better than the first check, because it tells you the
service has been answering continuously, not just at the moment you asked.

```bash
docker compose ps
```

```
NAME                 IMAGE                      SERVICE   STATUS
local-http-service   local-http-service:1.0.0   api       Up 7 seconds (healthy)
```

The word to look for is `(healthy)`. While the container is still booting it
says `(health: starting)`, which is the `start_period` grace window and is not
a failure.

**3. Ask for the detail**, including how many times it has restarted:

```bash
make status
```

```
health: healthy   running: true   restarts: 0   startedAt: 2026-12-02T06:57:19Z
```

A `restarts` count climbing on its own is the signal that something is wrong,
even while every individual check says healthy.

### The health check settings, and why

```yaml
healthcheck:
  test: ["CMD", "python", "/app/app/healthcheck.py"]
  interval: 10s
  timeout: 3s
  retries: 3
  start_period: 5s
```

- **`interval: 10s`** — often enough to notice a problem quickly, light enough
  that the probe costs nothing.
- **`timeout: 3s`** — generous for an in-process check with no network hop. If
  the app cannot answer its own health endpoint in 3 seconds, it is not healthy.
- **`retries: 3`** — three consecutive failures before the container is marked
  unhealthy, so one hiccup does not flip the status. Worst case detection time
  is about 30 seconds.
- **`start_period: 5s`** — failures during boot do not count against the retry
  budget. Without this, a slow start looks like a failure.

The probe is a small Python script, not `curl`. The runtime image is
`python:3.12-slim`, which ships neither curl nor wget. Installing curl purely
to probe ourselves would add packages, and therefore patching work and CVE
surface, to the shipping image. Python is already there, so we use it.

---

## How automatic recovery works

`docker-compose.yml` sets:

```yaml
restart: unless-stopped
```

When the process inside the container dies, the container exits, and the
Docker daemon starts it again. The daemon does this, not the application, so
it works even if the application is too broken to do anything itself.

**Why `unless-stopped` and not `always`.** Both restart a container whose
process dies. They differ after a machine reboot: `always` brings the
container back even if an engineer had deliberately stopped it, while
`unless-stopped` respects that decision. Honouring an explicit human stop is
the safer default.

### One thing that surprised me, and is worth knowing

The obvious way to test this is `docker kill`. **It does not work, and that is
correct behaviour.** I tried it first and the container stayed down:

```
Running=false  Status=exited  ExitCode=137  RestartCount=0  Policy=unless-stopped
```

Docker treats `docker kill` and `docker stop` as an operator deciding to stop
the container, and deliberately skips the restart policy. It would be wrong
for Docker to fight a human who just stopped something on purpose.

So `docker kill` tests the wrong thing. A real crash is the **application
process dying on its own, inside the container, with nobody having asked**.
That is what `scripts/crash-test.sh` simulates: it finds the uvicorn process
inside the container and sends it `SIGKILL` from inside. `SIGKILL` cannot be
caught, so uvicorn gets no chance to shut down tidily.

It kills uvicorn, not PID 1, on purpose. The kernel ignores `SIGKILL` sent to
PID 1 of a namespace from inside that same namespace, so killing PID 1 from
there would silently do nothing and the test would look like a pass when it
had not actually killed anything.

### Proof

```bash
make crash-test
```

Real output, captured in [`evidence/03-crash-recovery.txt`](evidence/03-crash-recovery.txt):

```
== 1. The service before the crash
{"status":"healthy","service":"local-http-service"}
StartedAt    : 2026-12-02T06:57:19.983630292Z
RestartCount : 0
host PID     : 7809

== 2. Finding the uvicorn process inside the container
uvicorn is PID 7 inside the container (PID 1 is tini)

== 3. Sending SIGKILL to the application process
SIGKILL sent to PID 7

== 4. Waiting for Docker's restart policy to bring it back
t+2  s running=true  health=starting  restarts=1
t+4  s running=true  health=starting  restarts=1
t+6  s running=true  health=healthy   restarts=1

== 5. The service after the crash
{"status":"healthy","service":"local-http-service"}
StartedAt    : 2026-12-02T06:58:21.331653628Z
RestartCount : 1
host PID     : 9137

== 6. Result
PASS
  The application process was killed without warning.
  Docker restarted the container on its own.
  RestartCount : 0 -> 1
  host PID     : 7809 -> 9137
  The health endpoint answers again, and Docker reports healthy.
```

Three numbers together make this proof rather than a claim: `RestartCount`
went up, `StartedAt` moved forward, and the host PID changed. Any one of them
alone could be argued with. All three cannot. Recovery took about six seconds,
most of which was the health check's `start_period`.

---

## Tests

```bash
make test
```

Seven tests, all against the real app object:

| Test | What it checks |
|---|---|
| `test_root_returns_200` | `GET /` returns 200 |
| `test_health_returns_200` | `GET /health` returns 200 |
| `test_health_body_reports_healthy` | the health body is exactly the documented shape |
| `test_root_body_reports_build_info` | the root body is exactly the documented shape |
| `test_health_is_json` | the content type is `application/json` |
| `test_unknown_path_returns_structured_404` | unknown paths get our JSON error, not HTML |
| `test_wrong_method_is_rejected` | `POST /health` returns 405 |

Output from a clean run, captured in
[`evidence/05-clean-start-full.txt`](evidence/05-clean-start-full.txt):

```
============================= test session starts ==============================
platform linux -- Python 3.12.16, pytest-8.3.4, pluggy-1.7.0
collected 7 items

tests/test_main.py::test_root_returns_200 PASSED                         [ 14%]
tests/test_main.py::test_health_returns_200 PASSED                       [ 28%]
tests/test_main.py::test_health_body_reports_healthy PASSED              [ 42%]
tests/test_main.py::test_root_body_reports_build_info PASSED             [ 57%]
tests/test_main.py::test_health_is_json PASSED                           [ 71%]
tests/test_main.py::test_unknown_path_returns_structured_404 PASSED      [ 85%]
tests/test_main.py::test_wrong_method_is_rejected PASSED                 [100%]

========================= 7 passed, 1 warning in 0.37s =========================
```

The tests assert the full response body, not just the status code. A test that
only checks `200` passes happily while the service returns the wrong thing.

They run inside the image's `test` stage, so they exercise the same Python
version and the same pinned dependencies that ship. You do not need Python
installed to run them.

---

## Logs and stopping

```bash
make logs                    # follow
docker compose logs --tail=50 api
```

```
local-http-service  | INFO:     Started server process [7]
local-http-service  | INFO:     Application startup complete.
local-http-service  | INFO:     Uvicorn running on http://0.0.0.0:8000
local-http-service  | INFO:     172.19.0.1:54784 - "GET /health HTTP/1.1" 200 OK
local-http-service  | 2026-12-02 06:51:06,742 INFO local-http-service 404 for path /nope
```

Logs go to stdout, which is where a container's logs belong. `PYTHONUNBUFFERED=1`
means they appear immediately rather than sitting in a buffer, which matters
when you are debugging a container that just died. Compose caps them at
3 files of 10 MB so a long-running laptop does not fill its disk.

```bash
make down     # stop and remove
make clean    # the above, plus remove this project's images
```

---

## What I would alert on

One alert, not a dashboard of them.

**Alert: the container restarted more than twice in ten minutes.**

```
increase(container_restart_count{name="local-http-service"}[10m]) > 2
```

Why this one and not "health check failing": a single health check failure is
usually noise, and the restart policy has probably already fixed it by the
time a human reads the page. That alert trains people to ignore it. A restart
*loop* is different. It means the thing that is supposed to fix the problem
has stopped working, so the service is now genuinely down for some fraction of
every minute and will stay that way until a person looks. It is rare, it is
always real, and it always needs a human. That is the bar an alert should meet.

The number two is a judgement call: one restart is a crash the system
absorbed, three in ten minutes is a pattern.

**Short runbook for that alert:**

1. `make status` — how many restarts, and how recent?
2. `docker compose logs --tail=100 api` — the traceback before each exit is
   the actual cause. Look at the *first* crash, not the most recent one.
3. `docker inspect --format='{{.State.ExitCode}} {{.State.OOMKilled}}' local-http-service`
   — exit `137` with `OOMKilled=true` means it hit the 256 MB memory limit, not
   an application bug. Raise the limit in `docker-compose.yml` and restart.
4. If it is an application bug and you need the service up now, roll back to
   the previous image tag. Fix forward afterwards, not at 3am.

---

## Known limitations

These are real and I would rather name them than have a reviewer find them.

- **One container, so there is a gap during a restart.** Recovery took about
  six seconds in the test above. For those six seconds the service returns
  nothing. Fixing that needs more than one instance and something in front of
  them, which is the next section.
- **An unhealthy container is not restarted.** Docker's restart policy reacts
  to the *process exiting*, not to the health check failing. A process that is
  alive but wedged, say an event loop blocked forever, will be marked
  `unhealthy` and then left alone. Docker Compose has no setting for this;
  Swarm, Kubernetes, and `willfarrell/autoheal` do. For a laptop service I
  accepted it and wrote it down rather than adding a sidecar.
- **No TLS.** Plain HTTP on localhost. TLS belongs at a reverse proxy or
  ingress in front, not inside this container.
- **No authentication.** Both endpoints are open. Correct for a health check,
  and there is nothing here worth protecting.
- **Health check is shallow by design.** It proves the process answers. With
  no dependencies, there is nothing deeper to check honestly.
- **Single worker.** Fine for this service. Real load would be handled by more
  containers, not more workers.
- **The version is hardcoded** in `app/main.py` rather than injected from the
  git SHA at build time. See below.
- **No CI.** The tests run locally. A GitHub Actions workflow running
  `make test` on every push would be about fifteen lines and is the obvious
  next commit.

---

## One thing I would change

**I would put a reverse proxy in front and run two instances, so an update or
a crash drops no requests.**

Right now the service is a single container. Any restart, whether from a crash
or from me deploying a new version, is a few seconds of downtime. The crash
test above measures it: about six seconds. On a laptop that is fine. For
anything real it is not, because it means every deploy is a small outage and
you end up deploying at night to avoid being noticed, which is how teams stop
deploying often.

Concretely: Caddy or nginx in front, two replicas of the app behind it, and
the proxy only sending traffic to instances whose health check passes. A
deploy then starts the new instance, waits for it to go healthy, shifts
traffic, and only then stops the old one. Nobody calling the service sees
anything.

I did not build it here because the brief asked for a service that is easy to
run, and a second container plus a proxy config is a real step up in how much
there is to understand and to break. The honest trade is that this version is
simpler to read and has a visible gap during restarts. I would rather ship the
simple version with the gap documented than the complex one with the gap
hidden.

If I had another hour, the order would be: GitHub Actions running `make test`
first, because a test nobody runs is not a test, then the proxy and two
instances.

---

## Verification

Everything in this README was run on this machine and captured. Raw output is
in [`evidence/`](evidence/).

| File | What it shows |
|---|---|
| `01-clean-start.txt` | teardown and fresh build from no image |
| `02-verify.txt` | both endpoints, the 404 shape, logs, `whoami`, image size |
| `03-crash-recovery.txt` | the passing crash test |
| `04-make-targets.txt` | `status`, `verify`, `test`, `restart` |
| `05-clean-start-full.txt` | the full from-zero run: `up`, `status`, `verify`, `test` |
| `06-docker-kill-is-not-a-crash.txt` | the failed first attempt and why it failed |

Tested on Windows 11 with Docker Desktop, Docker Engine 29.9.3 and Compose
5.7.1, driving Docker from Git Bash.

**What I did not test.** I did not test on Linux or macOS, or on an older
Docker version, though nothing here uses a recent feature. I did not test
behaviour across a host reboot. I did not load test. GNU make is not installed
on my machine, so I ran the Makefile inside a small container with make and
the Docker CLI, mounting the project and the Docker socket. That executes the
real Makefile against the real daemon, and the output in `evidence/` is from
those runs, but I have not run `make` from a native shell on this machine.

---

## A note on tooling

The brief suggested using Codex. I used Claude Code instead, as the agent
available in my setup. The workflow was the same as the brief describes: it
read the brief, proposed a plan, and I pushed back on it. The most useful push
was on the crash test. The first version used `docker kill`, I ran it, it
failed, and that failure is what produced the section above. I reviewed every
file, ran every command myself, and the evidence files are real output from
this machine, not generated text.

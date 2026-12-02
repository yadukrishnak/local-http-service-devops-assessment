# Two stages from one base.
#
#   runtime : what ships. App code and runtime deps only.
#   test    : runtime plus pytest and httpx, used by `make test`.
#
# Keeping the test tools out of the shipping image means the thing we run in
# production has a smaller package list and a smaller CVE surface. Both stages
# share the same base layers, so building the test stage is nearly free once
# the runtime stage is cached.

FROM python:3.12-slim AS runtime

# PYTHONDONTWRITEBYTECODE: no .pyc files, the layer stays clean and read-only.
# PYTHONUNBUFFERED: logs reach `docker logs` immediately instead of sitting in
# a buffer, which matters when you are debugging a container that just died.
ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1

WORKDIR /app

# Create the unprivileged user before we need it. A fixed UID keeps file
# ownership predictable if a volume is ever mounted in.
RUN useradd --create-home --uid 10001 --shell /usr/sbin/nologin appuser

# Dependencies are copied and installed before the app code. Application code
# changes far more often than the dependency list, so this ordering keeps the
# expensive pip layer cached across most rebuilds.
COPY requirements.txt ./
RUN pip install --no-cache-dir -r requirements.txt

COPY app/ ./app/

# Drop privileges. Everything from here runs as a normal user, so a remote
# code execution bug in the app does not hand over root inside the container.
USER appuser

EXPOSE 8000

# The image declares its own health check so `docker run` gets it too, not
# just `docker compose up`. Compose repeats it with its own intervals.
HEALTHCHECK --interval=10s --timeout=3s --start-period=5s --retries=3 \
    CMD ["python", "/app/app/healthcheck.py"]

# Exec form, so uvicorn is PID 1 and receives SIGTERM directly from Docker.
# With the shell form it would be a child of /bin/sh and would never see the
# signal, which turns every `docker stop` into a 10 second timeout kill.
CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000", "--workers", "1"]


FROM runtime AS test

USER root
COPY requirements-dev.txt ./
RUN pip install --no-cache-dir -r requirements-dev.txt
COPY pytest.ini ./
COPY tests/ ./tests/
USER appuser

CMD ["python", "-m", "pytest", "-v"]

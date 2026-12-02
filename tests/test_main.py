"""Tests for the local HTTP service.

These run against the app in-process with Starlette's TestClient. That is
fast and needs no running container, so the same tests work in CI, on a
laptop, and inside the image's test stage.
"""

import pytest
from fastapi.testclient import TestClient

from app.main import SERVICE_NAME, VERSION, app


@pytest.fixture(scope="module")
def client() -> TestClient:
    with TestClient(app) as test_client:
        yield test_client


def test_root_returns_200(client: TestClient) -> None:
    assert client.get("/").status_code == 200


def test_health_returns_200(client: TestClient) -> None:
    assert client.get("/health").status_code == 200


def test_health_body_reports_healthy(client: TestClient) -> None:
    body = client.get("/health").json()
    assert body == {"status": "healthy", "service": SERVICE_NAME}


def test_root_body_reports_build_info(client: TestClient) -> None:
    body = client.get("/").json()
    assert body == {
        "message": "Local HTTP service is running",
        "version": VERSION,
        "environment": "local",
    }


def test_health_is_json(client: TestClient) -> None:
    response = client.get("/health")
    assert response.headers["content-type"].startswith("application/json")


def test_unknown_path_returns_structured_404(client: TestClient) -> None:
    response = client.get("/does-not-exist")
    assert response.status_code == 404
    assert response.json()["error"] == "not_found"


def test_wrong_method_is_rejected(client: TestClient) -> None:
    assert client.post("/health").status_code == 405

"""Proof the SQLite fallback backend genuinely works at the API surface.

The suite's main path runs against real Postgres (revised decision 2026-11-30,
knowledge/local-postgres.md). db.py still carries the documented fallback
(TEST_DB_BACKEND=sqlite -> file-backed aiosqlite) so the done-gate never has a
hard dependency on a live DB (CONSTITUTION.md). These tests force the fallback
and exercise the dialect shim through the HTTP API only: $N->?N parameter
translation, TIMESTAMPTZ<->fixed-width UTC text, JSONB<->TEXT, the computed
boolean, and the partial unique index that prevents double booking on SQLite
too. One behaviour per test (gate 1).

Characterisation tests like the rest of the port (U1 finding F6). They use
their own ASGI client (not the Postgres-backed api_client fixtures) because
they swap the process-wide backend.
"""

import db
import httpx
import pytest
import pytest_asyncio
import server
from test_bookings_api import booking_body, future_slot, reset_slots

pytestmark = pytest.mark.asyncio(loop_scope="session")


@pytest_asyncio.fixture(loop_scope="session")
async def sqlite_client(
    monkeypatch: pytest.MonkeyPatch, tmp_path: pytest.TempPathFactory
) -> httpx.AsyncClient:
    await db.close_pool()  # drop the session's Postgres pool (if any)
    monkeypatch.setenv("TEST_DB_BACKEND", "sqlite")
    monkeypatch.setenv("TEST_DB_PATH", str(tmp_path / "fallback.sqlite3"))
    transport = httpx.ASGITransport(app=server.app)
    async with httpx.AsyncClient(transport=transport, base_url="http://testserver") as client:
        yield client
    await db.close_pool()  # restore: the next get_pool() reopens the normal backend


async def test_sqlite_fallback_booking_marks_slot_taken(
    sqlite_client: httpx.AsyncClient, headers: dict[str, str]
) -> None:
    reset = await reset_slots(
        sqlite_client, headers, future_slot("f1"), future_slot("f2", "Dr Fell")
    )
    assert reset.status_code == 200, reset.text
    booked = await sqlite_client.post(
        "/bookings", json=booking_body("f1", "Ada Obi", "ada@example.com"), headers=headers
    )
    assert booked.status_code == 201, booked.text
    body = booked.json()
    assert body["status"] == "confirmed"
    assert body["created_at"].endswith("Z")
    listed = await sqlite_client.get("/slots", headers=headers)
    assert listed.status_code == 200, listed.text
    assert {s["id"]: s["available"] for s in listed.json()["slots"]} == {"f1": False, "f2": True}


async def test_sqlite_fallback_double_booking_returns_409(
    sqlite_client: httpx.AsyncClient, headers: dict[str, str]
) -> None:
    await reset_slots(sqlite_client, headers, future_slot("dup"))
    first = await sqlite_client.post(
        "/bookings", json=booking_body("dup", "Ada Obi", "ada@example.com"), headers=headers
    )
    assert first.status_code == 201, first.text
    second = await sqlite_client.post(
        "/bookings", json=booking_body("dup", "Ben Cal", "ben@example.com"), headers=headers
    )
    assert second.status_code == 409, second.text
    assert second.json() == {"error": "slot already booked"}


async def test_sqlite_fallback_idempotency_replay(
    sqlite_client: httpx.AsyncClient, headers: dict[str, str]
) -> None:
    await reset_slots(sqlite_client, headers, future_slot("idem"))
    body = booking_body("idem", "Ida Obi", "ida@example.com")
    first = await sqlite_client.post(
        "/bookings", json=body, headers={**headers, "Idempotency-Key": "sqlite-idem"}
    )
    assert first.status_code == 201, first.text
    replay = await sqlite_client.post(
        "/bookings", json=body, headers={**headers, "Idempotency-Key": "sqlite-idem"}
    )
    assert replay.status_code == 201, replay.text
    assert replay.json() == first.json()


async def test_sqlite_fallback_cursor_pagination(
    sqlite_client: httpx.AsyncClient, headers: dict[str, str]
) -> None:
    await reset_slots(sqlite_client, headers, future_slot("q1"), future_slot("q2"))
    booked_ids = set()
    for slot_id in ("q1", "q2"):
        r = await sqlite_client.post(
            "/bookings", json=booking_body(slot_id, "Pat Page", "pat@example.com"), headers=headers
        )
        assert r.status_code == 201, r.text
        booked_ids.add(r.json()["id"])

    page1 = await sqlite_client.get(
        "/bookings", params={"email": "pat@example.com", "limit": 1}, headers=headers
    )
    assert page1.status_code == 200, page1.text
    assert len(page1.json()["bookings"]) == 1
    cursor = page1.json()["next_cursor"]
    assert cursor is not None

    page2 = await sqlite_client.get(
        "/bookings",
        params={"email": "pat@example.com", "limit": 1, "cursor": cursor},
        headers=headers,
    )
    assert page2.status_code == 200, page2.text
    assert len(page2.json()["bookings"]) == 1
    assert page2.json()["next_cursor"] is None
    seen = {b["id"] for b in page1.json()["bookings"]} | {b["id"] for b in page2.json()["bookings"]}
    assert seen == booked_ids

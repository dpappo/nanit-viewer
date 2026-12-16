import json
import stat
import subprocess
import sys
import time

import pytest

from nanit_viewer.app import create_app
from nanit_viewer.state import TokenStore
from nanit_viewer.app import acquire_instance_lock


def test_rotated_tokens_replace_old_pair_in_private_file(tmp_path):
    # Catches non-atomic updates or world-readable credential files.
    store = TokenStore(tmp_path / "state")
    store.save("access-one", "refresh-one")
    store.save("access-two", "refresh-two")
    assert store.load() == {"access_token": "access-two", "refresh_token": "refresh-two"}
    assert stat.S_IMODE(store.path.stat().st_mode) == 0o600
    assert stat.S_IMODE(store.path.parent.stat().st_mode) == 0o700
    store.clear()
    assert store.load() is None


async def test_foreign_origin_cannot_submit_credentials(aiohttp_client, tmp_path):
    client = await aiohttp_client(create_app(tmp_path / "state", tmp_path / "media"))
    response = await client.post("/api/login", json={"email": "x", "password": "y"},
                                 headers={"Origin": "https://attacker.example"})
    assert response.status == 403


async def test_rebinding_host_is_rejected(aiohttp_client, tmp_path):
    client = await aiohttp_client(create_app(tmp_path / "state", tmp_path / "media"))
    response = await client.get("/api/status", headers={"Host": "attacker.example:8080"})
    assert response.status == 403


async def test_status_and_failed_login_do_not_disclose_credentials(aiohttp_client, tmp_path):
    client = await aiohttp_client(create_app(tmp_path / "state", tmp_path / "media"))
    response = await client.get("/api/status")
    data = await response.json()
    assert data["authenticated"] is False
    assert data["cameras"] == []
    assert "access_token" not in json.dumps(data)
    response = await client.post("/api/login", json={"email": "", "password": "private-value"})
    assert response.status == 400
    assert "private-value" not in await response.text()


def test_another_service_cannot_open_same_account_store(tmp_path):
    first = acquire_instance_lock(tmp_path)
    try:
        with pytest.raises(RuntimeError):
            acquire_instance_lock(tmp_path)
    finally:
        first.close()
    second = acquire_instance_lock(tmp_path)
    second.close()


def test_native_helper_releases_lock_if_viewer_disappears(tmp_path):
    # Closing the app's end of the pipe also happens on a crash, without a quit request.
    with subprocess.Popen(
        [sys.executable, "-m", "nanit_viewer.app", "--data-dir", str(tmp_path),
         "--port", "0", "--instance-id", "test-viewer", "--watch-stdin"],
        stdin=subprocess.PIPE,
    ) as helper:
        try:
            deadline = time.monotonic() + 5
            while not (tmp_path / "instance.lock").exists():
                assert helper.poll() is None and time.monotonic() < deadline
                time.sleep(0.05)
            with pytest.raises(RuntimeError):
                acquire_instance_lock(tmp_path)
            helper.stdin.close()
            assert helper.wait(timeout=5) == 0
            with acquire_instance_lock(tmp_path):
                pass
        finally:
            if helper.poll() is None:
                helper.terminate()


async def test_native_readiness_identifies_exact_launched_service(aiohttp_client, tmp_path):
    client = await aiohttp_client(create_app(tmp_path / "state", tmp_path / "media", instance_id="launched-child"))
    response = await client.get("/api/status")
    assert (await response.json())["instance_id"] == "launched-child"


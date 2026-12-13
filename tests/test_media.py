import asyncio
from pathlib import Path
import sys
from types import SimpleNamespace

import pytest

from nanit_viewer.media import MediaBridge
from nanit_viewer.app import create_app


async def test_stop_reaps_encoder_and_removes_playback_buffer(tmp_path):
    bridge = MediaBridge(tmp_path / "media", tmp_path / "state")
    bridge.media_dir.mkdir()
    (bridge.media_dir / "index.m3u8").write_text("private playback buffer")
    bridge.process = await asyncio.create_subprocess_exec(sys.executable, "-c", "import time; time.sleep(60)")
    process = bridge.process
    await bridge.stop()
    assert process.returncode is not None
    assert list(bridge.media_dir.iterdir()) == []
    assert bridge.status()["state"] == "stopped"


async def test_stream_requires_login(aiohttp_client, tmp_path):
    client = await aiohttp_client(create_app(tmp_path / "state", tmp_path / "media"))
    response = await client.post("/api/start", json={"camera_uid": "unknown", "mode": "auto"})
    assert response.status == 401


async def test_start_failure_does_not_expose_token_or_leave_process(tmp_path):
    class UnreachableCamera:
        async def async_start(self):
            raise RuntimeError("rtmps://host/camera.private-access-token")

        async def async_stop(self):
            pass

    bridge = MediaBridge(tmp_path / "media", tmp_path / "state")
    await bridge.start(UnreachableCamera(), "cloud")
    await bridge.task
    result = bridge.status()
    assert result["state"] == "error"
    assert "private-access-token" not in str(result)
    assert bridge.process is None
    await bridge.stop()


async def test_invalid_mode_cannot_start_encoder(tmp_path):
    bridge = MediaBridge(tmp_path / "media", tmp_path / "state")
    with pytest.raises(ValueError):
        await bridge.start(None, "unexpected")
    assert bridge.process is None


async def test_live_playlist_waits_for_three_segments_before_player_start(tmp_path):
    # Native HLS must not be handed an underfilled live window.
    bridge = MediaBridge(tmp_path / "media", tmp_path / "state")
    bridge.media_dir.mkdir()
    bridge.process = SimpleNamespace(returncode=None)
    playlist = bridge.media_dir / "index.m3u8"
    playlist.write_text("#EXTM3U\n#EXTINF:1,\nseg1.ts\n")
    waiting = asyncio.create_task(bridge._wait_for_media())
    await asyncio.sleep(.25)
    early = waiting.done()
    playlist.write_text("#EXTM3U\n" + "#EXTINF:1,\nseg1.ts\n" * 3)
    await asyncio.wait_for(waiting, 1)
    assert early is False


async def test_stalled_encoder_cannot_remain_live(tmp_path, monkeypatch):
    import nanit_viewer.media as media
    monkeypatch.setattr(media, "STALL_TIMEOUT", .02)
    monkeypatch.setattr(media, "HEALTH_INTERVAL", .01)
    bridge = MediaBridge(tmp_path / "media", tmp_path / "state")
    bridge.media_dir.mkdir()
    (bridge.media_dir / "index.m3u8").write_text("frozen playlist")
    bridge.process = SimpleNamespace(returncode=None)
    with pytest.raises(RuntimeError, match="stalled"):
        await asyncio.wait_for(bridge._monitor("private-publication-url"), .5)


async def test_failed_encoder_explicitly_stops_camera_publication(tmp_path, monkeypatch):
    events = []
    class Camera:
        async def async_start(self):
            pass
        async def async_get_stream_rtmps_url(self):
            return "rtmps://host/private-access-token"
        async def async_start_streaming(self, **kwargs):
            events.append("started")
        async def async_stop_streaming(self):
            events.append("stopped")
        async def async_stop(self):
            events.append("closed")
    async def encoder_failure(source):
        raise RuntimeError("encoder unavailable")
    bridge = MediaBridge(tmp_path / "media", tmp_path / "state")
    monkeypatch.setattr(bridge, "_spawn", encoder_failure)
    await bridge.start(Camera(), "cloud")
    await bridge.task
    assert events == ["started", "stopped", "closed"]
    assert bridge.status()["state"] == "error"


async def test_auto_uses_cloud_after_lan_source_failure(tmp_path, monkeypatch):
    from aionanit.exceptions import NanitConnectionError
    class Camera:
        async def async_start(self): pass
        async def async_stop(self): pass
        async def async_stop_streaming(self): pass
    bridge = MediaBridge(tmp_path / "media", tmp_path / "state")
    async def no_lan(): raise TimeoutError
    async def cloud(): return "cloud-source", "cloud-publish"
    async def spawn(source):
        bridge.process = SimpleNamespace(returncode=0)
    async def ready(): pass
    async def monitor(source):
        assert bridge.status()["transport"] == "cloud"
        assert bridge.status()["state"] == "playing"
        raise NanitConnectionError("end synthetic test")
    monkeypatch.setattr(bridge, "_local_source", no_lan)
    monkeypatch.setattr(bridge, "_cloud_source", cloud)
    monkeypatch.setattr(bridge, "_spawn", spawn)
    monkeypatch.setattr(bridge, "_wait_for_media", ready)
    monkeypatch.setattr(bridge, "_monitor", monitor)
    await bridge.start(Camera(), "auto")
    await bridge.task
    assert bridge.status()["note"] == "Wi-Fi stream unavailable; using the cloud connection."


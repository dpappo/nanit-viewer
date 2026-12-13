"use strict";
const $ = (id) => document.getElementById(id);
let state, player, generation = -1, busy = false;
const video = $("video");
const nativeMode = new URLSearchParams(location.search).has("native");
if (nativeMode) document.body.classList.add("native");
window.addEventListener("toggle-sidebar", () => document.body.classList.toggle("sidebar-hidden"));
video.addEventListener("loadedmetadata", () => { $("quality").textContent = video.videoHeight ? `${video.videoHeight}p` : ""; });

function message(text) { $("message").textContent = text || ""; $("message").hidden = !text; }
const pip = $("pip");
const pipError = "Couldn’t change Picture in Picture. Try again from the video controls.";
const canFloatDocument = !!window.documentPictureInPicture?.requestWindow;
let floatingWindow;

// Move the existing decoder into a document PiP window so the zoom applies to the floating video.
async function openFloatingFeed() {
  const current = generation;
  const popup = await window.documentPictureInPicture.requestWindow({width: 400, height: 225});
  if (current !== generation || generation === -1) { popup.close(); return; }
  floatingWindow = popup;
  const doc = popup.document;
  doc.title = "Nanit Picture in Picture";
  const css = doc.createElement("link");
  css.rel = "stylesheet";
  css.href = new URL("/static/pip.css", location.href).href;
  doc.head.append(css);
  doc.body.append($("pip-controls").content.cloneNode(true));
  const viewport = doc.querySelector("main");
  const slider = doc.getElementById("zoom");
  const reset = doc.getElementById("reset");
  const audio = doc.getElementById("audio");
  const playback = doc.getElementById("playback");
  const original = video.parentElement;
  function updatePlayback() {
    playback.textContent = video.paused ? "Play" : "Pause";
  }
  playback.onclick = () => video.paused ? video.play().catch(() => {}) : video.pause();
  video.addEventListener("play", updatePlayback);
  video.addEventListener("pause", updatePlayback);
  updatePlayback();
  const restore = () => {
    if (floatingWindow !== popup) return;
    floatingWindow = null;
    video.removeEventListener("play", updatePlayback);
    video.removeEventListener("pause", updatePlayback);
    original.prepend(video);
    video.controls = true;
    video.style.removeProperty("transform");
    document.body.classList.toggle("playing", generation !== -1);
    updatePictureInPicture();
  };
  popup.addEventListener("pagehide", restore, {once: true});
  video.controls = false;
  viewport.append(video);
  document.body.classList.remove("playing");
  showFloatingMessage();
  updatePictureInPicture();
  audio.textContent = video.muted ? "Unmute" : "Mute";
  audio.onclick = () => {
    video.muted = !video.muted;
    audio.textContent = video.muted ? "Unmute" : "Mute";
  };

  let zoom = 1, x = 0.5, y = 0.5;
  try {
    const saved = JSON.parse(localStorage.getItem("pipFraming"));
    if (Array.isArray(saved) && saved.length === 3 && saved.every(Number.isFinite)) [zoom, x, y] = saved;
  } catch { /* Storage can be disabled. */ }
  function frame(value) {
    zoom = Math.max(1, Math.min(6, value));
    const margin = 0.5 / zoom;
    x = Math.max(margin, Math.min(1 - margin, x));
    y = Math.max(margin, Math.min(1 - margin, y));
    video.style.transform = `translate(${50 - x * zoom * 100}%, ${50 - y * zoom * 100}%) scale(${zoom})`;
    viewport.classList.toggle("zoomed", zoom > 1);
    slider.value = zoom;
    reset.textContent = zoom.toFixed(1) + "×";
    doc.getElementById("minus").disabled = zoom === 1;
    doc.getElementById("plus").disabled = zoom === 6;
    try { localStorage.setItem("pipFraming", JSON.stringify([zoom, x, y])); } catch {}
  }
  slider.oninput = () => frame(slider.valueAsNumber);
  doc.getElementById("minus").onclick = () => frame(zoom - 0.5);
  doc.getElementById("plus").onclick = () => frame(zoom + 0.5);
  reset.onclick = () => frame(1);
  viewport.ondblclick = (event) => {
    const rect = viewport.getBoundingClientRect();
    x = (event.clientX - rect.left) / rect.width;
    y = (event.clientY - rect.top) / rect.height;
    frame(zoom > 1 ? 1 : 2);
  };
  viewport.onpointerdown = (event) => viewport.setPointerCapture(event.pointerId);
  viewport.onpointermove = (event) => {
    if (!viewport.hasPointerCapture(event.pointerId) || zoom === 1) return;
    x -= event.movementX / (viewport.clientWidth * zoom);
    y -= event.movementY / (viewport.clientHeight * zoom);
    frame(zoom);
  };
  frame(zoom);
}

function showFloatingMessage() {
  $("placeholder-title").textContent = "Playing in Picture in Picture";
  $("placeholder-copy").textContent = "Choose Exit Picture in Picture to return here.";
}

function updatePictureInPicture() {
  const active = !!floatingWindow || document.pictureInPictureElement === video;
  pip.hidden = (!canFloatDocument && !(document.pictureInPictureEnabled && video.requestPictureInPicture)) ||
    generation === -1 || !video.videoWidth || !!video.error;
  pip.disabled = busy;
  pip.textContent = active ? "Exit Picture in Picture" : "Picture in Picture";
}
for (const event of ["loadedmetadata", "resize", "enterpictureinpicture", "leavepictureinpicture", "error"]) {
  video.addEventListener(event, updatePictureInPicture);
}
pip.addEventListener("click", async () => {
  if ($("message").textContent === pipError) message("");
  try {
    if (floatingWindow) floatingWindow.close();
    else if (document.pictureInPictureElement === video) await document.exitPictureInPicture();
    else if (canFloatDocument) await openFloatingFeed();
    else await video.requestPictureInPicture();
  } catch {
    message(pipError);
  }
});

async function api(path, data) {
  const response = await fetch(`/api/${path}`, data === undefined ? {} : {
    method: "POST", headers: {"Content-Type": "application/json"}, body: JSON.stringify(data)
  });
  const body = await response.json();
  if (!response.ok) throw new Error(body.error || "The connection failed. Please retry.");
  return body;
}
function unloadVideo() {
  floatingWindow?.close();
  if (document.pictureInPictureElement === video) document.exitPictureInPicture().catch(() => {});
  pip.hidden = true;
  if (player) { player.destroy(); player = null; }
  video.pause(); video.removeAttribute("src"); video.load();
  document.body.classList.remove("playing"); generation = -1;
}
function loadVideo(stream) {
  unloadVideo(); generation = stream.generation;
  const url = `${stream.playlist}?session=${stream.generation}`;
  if (video.canPlayType("application/vnd.apple.mpegurl")) {
    video.src = url;
  } else if (window.Hls && Hls.isSupported()) {
    player = new Hls({enableWorker: true, liveSyncDurationCount: 2, liveMaxLatencyDurationCount: 6});
    player.loadSource(url); player.attachMedia(video);
    player.on(Hls.Events.ERROR, (_event, data) => {
      if (data.fatal) message("Video playback was interrupted. Use Retry live view to reconnect.");
    });
  } else { message("This browser cannot play the video. Try the Mac app or a current browser."); return; }
  video.play().catch(() => {});
}
video.addEventListener("playing", () => {
  if (!floatingWindow) document.body.classList.add("playing");
  if ($("message").textContent.startsWith("Video playback was interrupted")) message("");
});
video.addEventListener("error", () => {
  if (state?.stream.state === "playing") {
    console.error("Player media error", video.error?.code, video.error?.message);
    message("Video playback was interrupted. Retry live view to reconnect.");
  }
});

function render(next) {
  state = next;
  $("sign-in").hidden = next.authenticated;
  $("controls").hidden = !next.authenticated;
  $("logout").hidden = !next.authenticated;
  $("login-form").hidden = next.mfa_required;
  $("mfa-form").hidden = !next.mfa_required;
  const selected = $("camera").value;
  const signature = JSON.stringify(next.cameras);
  if ($("camera").dataset.signature !== signature) {
    $("camera").replaceChildren(...next.cameras.map((camera) => new Option(camera.name, camera.uid)));
    $("camera").dataset.signature = signature;
    if (next.cameras.some((c) => c.uid === selected)) $("camera").value = selected;
  }
  const camera = next.cameras.find((c) => c.uid === $("camera").value);
  $("camera-title").textContent = camera?.name || "Your Nanit camera";
  $("empty-account").hidden = next.cameras.length > 0;
  $("play").disabled = busy || !camera;
  const stream = next.stream;
  const active = ["playing", "connecting"].includes(stream.state);
  $("play").hidden = active;
  $("stop").hidden = !active;
  $("play-label").textContent = stream.state === "stopped" ? "Start Live View" : "Reconnect";
  $("stream-note").textContent = stream.note || "";
  $("connection").textContent = stream.state === "playing" ? (stream.transport === "local" ? "Wi-Fi" : "Cloud") : stream.state === "connecting" ? "Connecting" : next.authenticated ? "Connected" : "Not connected";
  document.body.dataset.stream = stream.state;
  $("playback-status").textContent = stream.state === "playing" ? (stream.transport === "local" ? "Live · Wi-Fi connection" : "Live · Cloud connection") : "Live video and audio";
  $("placeholder-title").textContent = stream.state === "connecting" ? "Connecting to your camera…" : stream.state === "error" ? "Connection interrupted" : next.authenticated ? "Live view is paused" : "Your camera, right here.";
  $("placeholder-copy").textContent = stream.state === "connecting" ? "Getting video and audio ready." : next.authenticated ? "Choose Start Live View to watch your camera." : "Sign in to see live video and audio.";
  if (floatingWindow && stream.state === "playing") showFloatingMessage();
  if (nativeMode) window.webkit?.messageHandlers?.viewerState?.postMessage({title:camera?.name || "Nanit",status:$("connection").textContent});
  if (stream.state === "playing" && generation !== stream.generation) loadVideo(stream);
  if (stream.state !== "playing" && generation !== -1) unloadVideo();
  if (stream.error || next.error) message(stream.error || next.error);
}
async function refresh() { try { render(await api("status")); } catch { $("connection").textContent = "Viewer service unavailable"; } }
async function action(callback) {
  busy = true; message("");
  document.querySelectorAll("button").forEach((b) => b.disabled = true);
  try { await callback(); await refresh(); } catch (error) { message(error.message); }
  finally { busy = false; document.querySelectorAll("button").forEach((b) => b.disabled = false); if (state) render(state); }
}
$("login-form").addEventListener("submit", (event) => {
  event.preventDefault(); action(async () => {
    const result = await api("login", {email: $("email").value.trim(), password: $("password").value});
    $("password").value = "";
    if (result.mfa_required) { await refresh(); $("code").focus(); }
  });
});
$("mfa-form").addEventListener("submit", (event) => {
  event.preventDefault(); action(async () => { await api("login", {mfa_code: $("code").value.trim()}); $("code").value = ""; });
});
$("back-login").addEventListener("click", () => action(() => api("logout", {})));
$("logout").addEventListener("click", () => action(async () => { unloadVideo(); await api("logout", {}); }));
$("play").addEventListener("click", () => action(async () => {
  unloadVideo(); await api("start", {camera_uid: $("camera").value, mode: $("mode").value});
}));
$("stop").addEventListener("click", () => action(async () => { unloadVideo(); await api("stop", {}); }));
function selectionChanged() {
  if (["playing", "connecting"].includes(state?.stream.state)) {
    action(async () => { unloadVideo(); await api("start", {camera_uid:$("camera").value,mode:$("mode").value}); });
  } else if (state) render(state);
}
$("camera").addEventListener("change", selectionChanged);
$("mode").addEventListener("change", selectionChanged);
refresh(); setInterval(refresh, 1500);

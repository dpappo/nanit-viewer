# Nanit streaming findings

Investigated and tested October 24, 2026 on the owner's Mac and unsubscribed Nanit account.

## Device-tested result

The custom client successfully signed in, discovered the paired camera and received real video and audio through two paths:

| Path | Observed result |
|---|---|
| Camera → Mac over Wi-Fi | Local RTMPS publication, converted to loopback HLS; 1920×1080 H.264 Main, 10 fps, AAC LC mono at 44.1 kHz. Actual frames and audio were decoded by FFmpeg and video displayed in the browser. |
| Nanit cloud → Mac | Authenticated cloud RTMPS playback; 1920×1080 H.264 and AAC audio. Video displayed in the browser and native Mac window. |

The account had no paid subscription. Nanit's official website showed an upgrade offer; the authenticated camera-stream paths above worked with that account. This establishes the behavior tested on this device, not a guarantee about every account or future firmware.

The final native app uses SwiftUI and AVKit. In that launch context, LAN publication timed out and Automatic mode successfully fell back to cloud; native Wi-Fi reception is not yet verified. The timeout's cause is unresolved. The final sidebar-free layout displayed real cloud video at 1080p, and its Settings popover exposed connection mode and sign-out.

## What REA established

Used the requested [REA project](https://github.com/morluto/rea), published npm package `rea-agents@6.7.0`. It was run locally through its CLI, without registering a global MCP server or changing Codex configuration.

Downloaded 39 JavaScript resources explicitly referenced by Nanit's public homepage (2,009,088 bytes), retaining URLs and SHA-256 hashes. Analyzed these two player-bearing files as inert syntax:

- `/_next/static/chunks/7287-a9b9da1d30865713.js`
- `/_next/static/chunks/app/%5Blocale%5D/(main-v2)/(home)/page-94632ad04b4d0f94.js`

REA reported two parsed JavaScript files, zero parse failures, 54,502 visited AST nodes and 127 findings. It recovered a static application/semantic graph. The other 39 inventoried files were outside selected analysis scope. REA's output does not prove that a static path ran on the camera.

Manual tracing of the same hashed source bytes identified:

- The website's HLS path uses `https://media-web-secured.nanit.com/hls/babies/{baby_uid}.m3u8`, with credentialed requests.
- Its newer player uses `RTCPeerConnection`, receive-only video/audio transceivers and a signaling data channel. The browser submits its SDP offer to a Next.js server action named `sendWebRtcOffer`, then applies the returned SDP answer. That server action's backend implementation is not included in the client bundle.
- The source selects WebRTC for `gen_3`, or `gen_2` firmware at least `6.57.0`; other hardware uses HLS.
- The client includes Nanit protobuf streaming/control types, corroborating the independently published protocol implementations.

The working viewer uses the separately verified RTMPS camera protocol below. It does not invoke the website's subscription-gated player or claim to have recovered its backend code.

## Working protocol sequence

1. `POST https://api.nanit.com/login` with JSON `email` and `password`. The inspected client sends `nanit-api-version: 1` and Nanit's native-client User-Agent. A server-provided `mfa_token` triggers another login request including that challenge and `mfa_code`. Actual MFA was not needed during this test.
2. Keep the returned access/refresh pair on the server. `POST /tokens/refresh` rotates tokens; persist the replacement pair atomically and serialize refreshes. Use only one process for each saved session.
3. `GET /babies` with the raw access token in `Authorization`. `baby.uid` identifies media; `baby.camera_uid` identifies camera control. Do not interchange them.
4. Open `wss://api.nanit.com/focus/cameras/{camera_uid}/user_connect` with `Authorization: Bearer {access_token}`. Messages are binary protobuf, rather than JSON.
5. For LAN media, start the Mac's RTMPS receiver and send a `PUT_STREAMING` request containing `StreamIdentifier.MOBILE`, `StreamingStatus.STARTED` and the receiver's URL. The camera initiates the connection to the Mac; scanning for an open RTSP port on the camera is not the streaming mechanism used here.
6. For cloud media, request streaming and read `rtmps://media-secured.nanit.com/nanit/{baby_uid}.{access_token}`. Treat that whole URL as a credential and keep it out of the browser and logs.
7. Maintain the control session and publication requests while watching. Send `StreamingStatus.STOPPED` before closing the session on normal stop or failed startup.

The generated schema used in the successful test defines `Message.REQUEST=1`, `RequestType.PUT_STREAMING=2`, `StreamIdentifier.MOBILE=2`, `StreamingStatus.STARTED=0`, `STOPPED=1`. Wire fields: `Message.type=1`, `Message.request=2`; `Request.id=1`, `Request.type=2`, `Request.streaming=4`; `Streaming.id=1`, `Streaming.status=2`, `Streaming.rtmp_url=3`, `Streaming.attempts=4`. STARTED is the protobuf default enum value, so its field may be omitted from serialized messages.

The local receiver advertises an RTMPS URL with a random per-session stream key. Its certificate encrypts transport; camera-to-receiver endpoint identity is not mutually authenticated by a public certificate chain. The receiver binds the Mac's Wi-Fi address, accepts local peers, and serves an additional private HTTP-FLV stream only on loopback. FFmpeg repackages video and encodes browser-compatible audio into a short-lived HLS buffer. Camera access tokens remain in the backend.

## Source foundation and evidence boundaries

The implementation reuses the MIT-licensed [aionanit source at commit 86af96e](https://github.com/wealthystudent/ha-nanit/tree/86af96e13e3ecdce206c127ac091e570a2584f12/packages/aionanit). Its [camera streaming methods](https://github.com/wealthystudent/ha-nanit/blob/86af96e13e3ecdce206c127ac091e570a2584f12/packages/aionanit/aionanit/camera.py), [REST client](https://github.com/wealthystudent/ha-nanit/blob/86af96e13e3ecdce206c127ac091e570a2584f12/packages/aionanit/aionanit/rest.py) and [local receiver](https://github.com/wealthystudent/ha-nanit/blob/86af96e13e3ecdce206c127ac091e570a2584f12/packages/aionanit/aionanit/local_stream/server.py) supplied concrete protocol behavior, which the device tests then confirmed.

The current integration reports that direct camera control on historical port 442 is rejected by current firmware, and uses cloud signaling for LAN video. This viewer follows that route. No firmware was flashed, no camera credentials were guessed, and no offline-control or RTSP/ONVIF support is asserted. [Current integration notes](https://github.com/wealthystudent/ha-nanit/blob/86af96e13e3ecdce206c127ac091e570a2584f12/README.md#local-connection).

The original initialization path requests camera metadata and subscribes to sensor pushes. It does not issue persistent camera-setting, light, playback or breathing-monitor changes in the inspected path. A dedicated video-only client could remove that extra metadata traffic later.

Nanit documents its official browser viewer separately, including paid-plan requirements. The custom client does not use that viewer. [Nanit web-view documentation](https://support.nanit.com/en_us/access-your-nanit-camera-stream-via-web-app-SJUJXhCKxg).

HLS startup waits for three completed segments and retains removed segments briefly, addressing the first browser-start interruption observed during testing. See [RFC 8216 live playlist behavior](https://datatracker.ietf.org/doc/html/rfc8216#section-6.2.2). A failed/stalled Wi-Fi session falls back to cloud in Automatic mode; an unavailable cloud stream produces an error and Retry action.

## Practical limits

Cloud authentication and signaling are still required. The app is local to this Mac; it is not a redistributed, self-contained Python/FFmpeg runtime. Actual MFA and uninterrupted operation across long-duration token renewal were not exercised. Camera publication stop is attempted with a bounded wait; behavior after abrupt power loss or process kill is controlled by the camera and was not measured.

Public-client REA evidence and its source-hash manifest are saved with the deliverables. They contain public application artifacts and analysis, not account credentials or camera footage.

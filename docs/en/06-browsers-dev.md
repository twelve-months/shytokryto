# Browsers, WebRTC Calls & Local Development

## Per-Browser Protection in the Browsers Tab

`shytokryto` detects Safari alongside all Chromium and Gecko browsers (Chrome, Brave, Arc, Edge, Vivaldi, Opera, Firefox, Zen) and renders a dedicated card for each (your default system browser stays pinned first; remaining browsers sort alphabetically without jumping when toggles change):

- **Safari (macOS System Protection):** protected by system `TUN`, Strict Lockdown `Kill Switch`, and WebKit `mDNS` WebRTC masking. Install `uBlock Origin Lite` from the App Store and **disable iCloud Private Relay** in iCloud settings so Safari follows your regional routing categories and `RU`/`BY`/`AZ` directions instead of Apple relays.
- **Chromium & Gecko:** the **Privacy Policies** toggle disables built-in browser DoH (forcing DNS through encrypted `Fake-IP` and pinned Control D / RethinkDNS), disables browser HTTP/3 QUIC (`QuicAllowed = false` / `network.http.http3.enabled = false`, avoiding silent `UDP/443 REJECT` timeouts so YouTube and HTTPS load directly over HTTP/2 TCP), blocks Wi‑Fi geolocation, and restricts cross-site tracking.
- Inside each card you can toggle individual extensions, or use toolbar actions to apply policies and extensions across all browsers at once.

> Quit and relaunch browsers via `Cmd+Q` after changing policies or extensions.

## Three Curated Extensions — and Why Extra Extensions Hurt

1. **Spoof Timezone** — matches JavaScript `Intl`/`Date` timezone to your exit IP country (click **Update Timezone from IP** and enable auto-update).
2. **WebRTC Leak Prevent** — enforces WebRTC leak protection inside Chromium.
3. **uBlock Origin Lite** (Chromium; skipped automatically on **Brave** because **Brave Shields** is built in) or **uBlock Origin** (Firefox / Zen) — blocks ads and trackers cleanly (`EasyPrivacy` & `Peter Lowe` recommended).

> **Should I install extra extensions like CanvasBlocker, Chameleon, User-Agent Switcher, Privacy Badger, or FoxyProxy?**
> **No.** Randomizing `Canvas`/`WebGL` or spoofing `User-Agent` on macOS spikes browser fingerprint entropy, triggering endless Cloudflare Turnstile and banking CAPTCHAs, while proxy switchers hijack routing away from system `TUN`. Our 3 curated extensions + policies are complete and sufficient.

Use the built-in **Live Privacy Test** (`127.0.0.1` local lab) at the bottom of **Browsers** to verify IPv4, IPv6 block, WebRTC ICE, timezone, and geolocation in one click.

## WebRTC Call Mode & UDP Security

The **Strict WebRTC UDP Block** toggle controls how browser voice and video calls behave:

- **ON (`disable_non_proxied_udp`)** — completely blocks direct browser WebRTC UDP connections.
- **OFF (`default_public_interface_only`)** — keeps local LAN addresses (`192.168.x.x`, `10.x.x.x`) hidden while enabling Google Meet, Discord, and Telegram Web calls through the automatic hidden 1-hop **`Calls Auto`** (`Звонки Авто`) pool (`VPN Быстрый Авто → VPS → VPN Авто` in Mihomo and 1-hop failover in `sing-box`, with `packet-encoding: xudp`, without UDP `Hysteria2` racing signaling — `VPS (Hysteria2)` is only used in `vps_only` — with `endpoint_independent` UDP NAT, Real-IP DNS, TCP-only `geoip-ru/by/az`, and instant IPv6 leak reject). All UDP traffic is captured by system `TUN`, and media remains end-to-end encrypted via `DTLS-SRTP`.

## Local Development, Docker & Home Network

- `localhost`, `*.localhost`, `*.local`, `*.lan`, `*.home.arpa`, `*.internal`, and `host.docker.internal` resolve via system DNS without `Fake-IP` and always route directly past the tunnel (including OpenWrt and Keenetic router web admin panels).
- The isolated `pf` anchor (`com.apple/shytokryto`) leaves Docker Desktop and OrbStack bridge subnets (`172.16.0.0/12`) untouched.
- With per-profile **Local Network Bypass · LAN, AirDrop & Printers (`lanBypass`)** enabled, mobile devices on the same Wi‑Fi can reach local Mac dev servers via the Mac's LAN address (`ipconfig getifaddr en0` or **System Settings → Wi‑Fi → Details**).

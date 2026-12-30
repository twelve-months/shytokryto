#!/usr/bin/env python3
"""Unprivileged userspace Mihomo chaos/failover & file-lock stress tests (no emulators, zero root)."""

from __future__ import annotations

import concurrent.futures
import http.server
import json
import pathlib
import socket
import socketserver
import subprocess
import sys
import tempfile
import threading
import time
import urllib.error
import urllib.request

from _helpers import ROOT, find_mihomo


def _free_port() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.bind(("127.0.0.1", 0))
        return int(s.getsockname()[1])


class _OriginHandler(http.server.BaseHTTPRequestHandler):
    hits = 0
    lock = threading.Lock()

    def do_GET(self):
        with self.lock:
            _OriginHandler.hits += 1
        body = b"ok-from-origin"
        self.send_response(200 if self.path == "/ok" else 204)
        self.send_header("Content-Length", str(len(body if self.path == "/ok" else b"")))
        self.end_headers()
        if self.path == "/ok":
            self.wfile.write(body)

    def log_message(self, format, *args):
        return


def _make_upstream_proxy_class():
    class _UpstreamHTTPProxy(socketserver.StreamRequestHandler):
        # Controlled per server instance via self.server.state
        def handle(self):
            st = self.server.state
            with st["lock"]:
                if not st["alive"]:
                    try:
                        self.connection.shutdown(socket.SHUT_RDWR)
                    except OSError:
                        pass
                    self.connection.close()
                    return
                st["hits"] += 1

            try:
                raw = b""
                while b"\r\n\r\n" not in raw:
                    chunk = self.connection.recv(4096)
                    if not chunk:
                        return
                    raw += chunk
                    if len(raw) > 32768:
                        return
                head, rest = raw.split(b"\r\n\r\n", 1)
                req_line = head.split(b"\r\n", 1)[0].decode("latin1")
                parts = req_line.split()
                if len(parts) < 2:
                    return
                method, target = parts[0], parts[1]

                # Handle CONNECT tunnel or plain HTTP proxy forward to 127.0.0.1:<origin>
                if method.upper() == "CONNECT":
                    host, port_s = target.rsplit(":", 1)
                    up = socket.create_connection((host, int(port_s)), timeout=3)
                    self.connection.sendall(b"HTTP/1.1 200 Connection Established\r\n\r\n")
                    _relay_bidirectional(self.connection, up)
                else:
                    # Absolute URI: http://127.0.0.1:<port>/path
                    after = target.split("://", 1)[1]
                    hostport, path = (after.split("/", 1) + [""])[:2]
                    host, port_s = hostport.rsplit(":", 1)
                    up = socket.create_connection((host, int(port_s)), timeout=3)
                    try:
                        fwd = f"{method} /{path} HTTP/1.1\r\nHost: {hostport}\r\nConnection: close\r\n\r\n".encode("latin1")
                        up.sendall(fwd + rest)
                        while True:
                            buf = up.recv(8192)
                            if not buf:
                                break
                            self.connection.sendall(buf)
                    finally:
                        up.close()
            except OSError:
                return

    return _UpstreamHTTPProxy


def _relay_bidirectional(a: socket.socket, b: socket.socket) -> None:
    def _pipe(src: socket.socket, dst: socket.socket):
        try:
            while True:
                data = src.recv(8192)
                if not data:
                    break
                dst.sendall(data)
        except OSError:
            pass
        finally:
            try:
                dst.shutdown(socket.SHUT_WR)
            except OSError:
                pass

    t1 = threading.Thread(target=_pipe, args=(a, b), daemon=True)
    t2 = threading.Thread(target=_pipe, args=(b, a), daemon=True)
    t1.start()
    t2.start()
    t1.join(timeout=3)
    t2.join(timeout=3)


class _ThreadingTCPServer(socketserver.ThreadingMixIn, socketserver.TCPServer):
    allow_reuse_address = True
    daemon_threads = True

    def __init__(self, server_address, RequestHandlerClass, state):
        self.state = state
        super().__init__(server_address, RequestHandlerClass)


def _api_get(ctrl_port: int, path: str, secret: str) -> dict:
    req = urllib.request.Request(
        f"http://127.0.0.1:{ctrl_port}{path}",
        headers={"Authorization": f"Bearer {secret}"},
    )
    with urllib.request.urlopen(req, timeout=4) as resp:
        return json.loads(resp.read().decode("utf-8"))


def _via_proxy_get(mixed_port: int, url: str) -> tuple[int, str]:
    opener = urllib.request.build_opener(
        urllib.request.ProxyHandler({"http": f"http://127.0.0.1:{mixed_port}"})
    )
    try:
        with opener.open(url, timeout=4) as resp:
            return int(resp.status), resp.read().decode("utf-8", errors="ignore")
    except urllib.error.HTTPError as e:
        return int(e.code), ""


def _wait_api_ready(ctrl_port: int, secret: str, proc: subprocess.Popen) -> None:
    deadline = time.monotonic() + 8.0
    while time.monotonic() < deadline:
        if proc.poll() is not None:
            raise RuntimeError(f"mihomo exited prematurely with rc={proc.returncode}")
        try:
            _api_get(ctrl_port, "/version", secret)
            return
        except Exception:
            time.sleep(0.1)
    raise RuntimeError("Timed out waiting for userspace mihomo external-controller")


def _cleanup_proc(proc: subprocess.Popen | None) -> None:
    if proc is None:
        return
    if proc.poll() is None:
        proc.terminate()
        try:
            proc.wait(timeout=3)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait(timeout=3)


def test_file_lock_concurrency_stress() -> None:
    if str(ROOT / "cli") not in sys.path:
        sys.path.insert(0, str(ROOT / "cli"))
    import _common

    with tempfile.TemporaryDirectory(prefix="shytokryto_lock_stress_") as td:
        tp = pathlib.Path(td)
        lock_file = tp / "shared.lock"
        state_file = tp / "shared.json"
        _common.atomic_write_json(state_file, {"counter": 0})

        def worker(iters: int) -> None:
            for _ in range(iters):
                with _common.file_lock(lock_file, exclusive=True):
                    obj = json.loads(state_file.read_text(encoding="utf-8"))
                    obj["counter"] = int(obj["counter"]) + 1
                    _common.atomic_write_json(state_file, obj)

        with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
            futs = [pool.submit(worker, 25) for _ in range(8)]
            for fut in futs:
                fut.result()

        final = json.loads(state_file.read_text(encoding="utf-8"))
        assert final["counter"] == 200, f"Lost update under file_lock stress: {final}"


def test_userspace_mihomo_chaos_failover() -> None:
    mh = find_mihomo()
    assert mh, "mihomo binary required for userspace chaos failover test"

    origin_srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), _OriginHandler)
    origin_port = int(origin_srv.server_address[1])
    t_origin = threading.Thread(target=origin_srv.serve_forever, daemon=True)
    t_origin.start()

    proxy_cls = _make_upstream_proxy_class()
    state_a = {"alive": True, "hits": 0, "lock": threading.Lock()}
    state_b = {"alive": True, "hits": 0, "lock": threading.Lock()}
    srv_a = _ThreadingTCPServer(("127.0.0.1", 0), proxy_cls, state_a)
    srv_b = _ThreadingTCPServer(("127.0.0.1", 0), proxy_cls, state_b)
    port_a = int(srv_a.server_address[1])
    port_b = int(srv_b.server_address[1])
    threading.Thread(target=srv_a.serve_forever, daemon=True).start()
    threading.Thread(target=srv_b.serve_forever, daemon=True).start()

    mixed_fb = _free_port()
    ctrl_fb = _free_port()
    mixed_rej = _free_port()
    ctrl_rej = _free_port()
    secret = "stress_test_bearer_secret_only"
    proc_fb: subprocess.Popen | None = None
    proc_rej: subprocess.Popen | None = None

    try:
        with tempfile.TemporaryDirectory(prefix="shytokryto_chaos_mh_") as td:
            tp = pathlib.Path(td)
            fb_dir = tp / "fb"
            rej_dir = tp / "rej"
            fb_dir.mkdir()
            rej_dir.mkdir()

            probe_url = f"http://127.0.0.1:{origin_port}/generate_204"
            fb_cfg = f"""
mixed-port: {mixed_fb}
allow-lan: false
bind-address: 127.0.0.1
mode: rule
log-level: silent
external-controller: 127.0.0.1:{ctrl_fb}
secret: "{secret}"
tun:
  enable: false
proxies:
  - name: "proxy-a"
    type: http
    server: 127.0.0.1
    port: {port_a}
  - name: "proxy-b"
    type: http
    server: 127.0.0.1
    port: {port_b}
proxy-groups:
  - name: "FB-Pool"
    type: fallback
    url: "{probe_url}"
    interval: 1
    timeout: 1200
    max-failed-times: 1
    proxies:
      - "proxy-a"
      - "proxy-b"
rules:
  - MATCH,FB-Pool
"""
            (fb_dir / "config.yaml").write_text(fb_cfg, encoding="utf-8")

            # Fail-closed vpn_only 0-node sentinel config
            rej_cfg = f"""
mixed-port: {mixed_rej}
allow-lan: false
bind-address: 127.0.0.1
mode: rule
log-level: silent
external-controller: 127.0.0.1:{ctrl_rej}
secret: "{secret}"
tun:
  enable: false
proxies: []
proxy-groups:
  - name: "Zero-Nodes"
    type: select
    proxies:
      - REJECT
rules:
  - MATCH,Zero-Nodes
"""
            (rej_dir / "config.yaml").write_text(rej_cfg, encoding="utf-8")

            proc_fb = subprocess.Popen(
                [mh, "-d", str(fb_dir), "-f", str(fb_dir / "config.yaml")],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )
            proc_rej = subprocess.Popen(
                [mh, "-d", str(rej_dir), "-f", str(rej_dir / "config.yaml")],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )
            _wait_api_ready(ctrl_fb, secret, proc_fb)
            _wait_api_ready(ctrl_rej, secret, proc_rej)

            # (a) Healthy primary: FB-Pool selects proxy-a & serves HTTP 200
            for attempt in range(8):
                try:
                    _api_get(ctrl_fb, f"/group/FB-Pool/delay?url=http%3A%2F%2F127.0.0.1%3A{origin_port}%2Fgenerate_204&timeout=1500", secret)
                    break
                except Exception:
                    if attempt == 7:
                        raise
                    time.sleep(0.15)
            fb_info = _api_get(ctrl_fb, "/proxies/FB-Pool", secret)
            assert fb_info.get("now") == "proxy-a", f"Expected primary proxy-a initially, got {fb_info}"
            st1, b1 = _via_proxy_get(mixed_fb, f"http://127.0.0.1:{origin_port}/ok")
            assert st1 == 200 and b1 == "ok-from-origin", f"Initial HTTP request failed: {st1} {b1!r}"
            assert state_a["hits"] >= 1

            # (b) Chaos kill proxy-a -> fallback switches automatically to proxy-b
            with state_a["lock"]:
                state_a["alive"] = False
            switched = False
            for _ in range(15):
                try:
                    _api_get(ctrl_fb, f"/group/FB-Pool/delay?url=http%3A%2F%2F127.0.0.1%3A{origin_port}%2Fgenerate_204&timeout=1000", secret)
                except Exception:
                    pass
                fb_info = _api_get(ctrl_fb, "/proxies/FB-Pool", secret)
                if fb_info.get("now") == "proxy-b":
                    switched = True
                    break
                time.sleep(0.15)
            assert switched, f"FB-Pool failed to fail over to proxy-b: {fb_info}"
            hits_b_before = state_b["hits"]
            st2, b2 = _via_proxy_get(mixed_fb, f"http://127.0.0.1:{origin_port}/ok")
            assert st2 == 200 and b2 == "ok-from-origin", f"Failover HTTP request failed: {st2}"
            assert state_b["hits"] > hits_b_before, "Traffic did not flow through tier-2 proxy-b after failover"

            # (c) Recovery: revive proxy-a -> fallback automatically returns to primary proxy-a
            with state_a["lock"]:
                state_a["alive"] = True
            recovered = False
            for _ in range(15):
                try:
                    _api_get(ctrl_fb, f"/group/FB-Pool/delay?url=http%3A%2F%2F127.0.0.1%3A{origin_port}%2Fgenerate_204&timeout=1000", secret)
                except Exception:
                    pass
                fb_info = _api_get(ctrl_fb, "/proxies/FB-Pool", secret)
                if fb_info.get("now") == "proxy-a":
                    recovered = True
                    break
                time.sleep(0.15)
            assert recovered, f"FB-Pool did not recover back to proxy-a: {fb_info}"
            hits_a_before = state_a["hits"]
            st3, b3 = _via_proxy_get(mixed_fb, f"http://127.0.0.1:{origin_port}/ok")
            assert st3 == 200 and b3 == "ok-from-origin"
            assert state_a["hits"] > hits_a_before

            # (d) Zero-node fail-closed sentinel REJECT: outbound request must fail with 0 hits on origin
            with _OriginHandler.lock:
                hits_before_rej = _OriginHandler.hits
            rej_leaked = False
            try:
                st_rej, _ = _via_proxy_get(mixed_rej, f"http://127.0.0.1:{origin_port}/ok")
                if st_rej == 200:
                    rej_leaked = True
            except Exception:
                pass
            with _OriginHandler.lock:
                hits_after_rej = _OriginHandler.hits
            assert not rej_leaked and hits_after_rej == hits_before_rej, (
                f"Fail-closed REJECT leaked directly to origin! hits={hits_before_rej}->{hits_after_rej}"
            )
    finally:
        _cleanup_proc(proc_fb)
        _cleanup_proc(proc_rej)
        srv_a.shutdown()
        srv_a.server_close()
        srv_b.shutdown()
        srv_b.server_close()
        origin_srv.shutdown()
        origin_srv.server_close()


def run_all() -> bool:
    test_file_lock_concurrency_stress()
    test_userspace_mihomo_chaos_failover()
    print("[OK] Userspace mihomo chaos failover, zero-node REJECT, and file_lock stress passed")
    return True


if __name__ == "__main__":
    sys.exit(0 if run_all() else 1)

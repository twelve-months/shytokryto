// Copyright (c) 2026 twelve-months
// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0

import Cocoa
import Darwin
import Foundation

struct BrowserTestReport: Equatable {
    var browserName: String = ""
    var timestamp: Date = Date()
    var ipv4: String = ""
    var ipv6Blocked: Bool = true
    var ipv6Address: String = ""
    var webrtcLeaked: Bool = false
    var webrtcIps: [String] = []
    var timezone: String = ""
    var geoBlocked: Bool = true
    var geoDetail: String = ""
    var userAgent: String = ""
}

/// Lightweight ephemeral 127.0.0.1 HTTP server that runs a real in-browser privacy check
/// (IPv4, IPv6, WebRTC ICE, TimeZone, Geolocation) and receives the JSON result back into shytokryto.app.
final class BrowserTestServer: ObservableObject {
    @Published var isRunning: Bool = false
    @Published var statusMessage: String = ""
    @Published var lastReport: BrowserTestReport? = nil
    var onFinished: ((BrowserTestReport) -> Void)? = nil

    private var listenFD: Int32 = -1
    private var serverGeneration: UInt64 = 0
    private var stopped: Bool = false
    private let fdLock = NSLock()
    private var cancelWork: DispatchWorkItem?
    private let queueKey = DispatchSpecificKey<UInt8>()
    private lazy var queue: DispatchQueue = {
        let q = DispatchQueue(label: "shytokryto.browsertest.server", qos: .userInitiated)
        q.setSpecific(key: queueKey, value: 1)
        return q
    }()

    deinit {
        cancelWork?.cancel()
        fdLock.lock()
        self.serverGeneration &+= 1
        self.stopped = true
        let fd = listenFD
        listenFD = -1
        fdLock.unlock()
        if fd >= 0 {
            Darwin.shutdown(fd, SHUT_RDWR)
            Darwin.close(fd)
        }
    }

    private static let shieldIconData: Data = {
        if let url = Bundle.main.url(forResource: "shield-web", withExtension: "png"),
           let data = try? Data(contentsOf: url) {
            return data
        }
        if !WORK_DIR_PATH.isEmpty {
            let fallback = URL(fileURLWithPath: WORK_DIR_PATH + "/macos/Assets/shield-web.png")
            if let data = try? Data(contentsOf: fallback) {
                return data
            }
        }
        return Data()
    }()

    func startAndOpen(browser: DetectedBrowser?, defaultBrowserName: String = "", expectedIp: String, lang: AppLang) {
        stop()
        let bName: String
        if let br = browser {
            bName = br.name
        } else if !defaultBrowserName.isEmpty {
            bName = "\(L(lang, "По умолчанию", "Default")) · \(defaultBrowserName)"
        } else {
            bName = L(lang, "Браузер по умолчанию", "Default Browser")
        }

        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else {
            statusMessage = L(lang, "Не удалось запустить локальный сервер теста", "Failed to start local test server")
            return
        }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0 // ephemeral port
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

        let bindOk = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindOk == 0, Darwin.listen(fd, 8) == 0 else {
            Darwin.close(fd)
            statusMessage = L(lang, "Не удалось занять локальный порт", "Failed to bind local port")
            return
        }
        let curFlags = Darwin.fcntl(fd, F_GETFL, 0)
        if curFlags >= 0 {
            _ = Darwin.fcntl(fd, F_SETFL, curFlags | O_NONBLOCK)
        }

        var boundAddr = sockaddr_in()
        var boundLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &boundAddr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &boundLen)
            }
        }
        let port = Int(UInt16(bigEndian: boundAddr.sin_port))
        let resultNonce = SecretsVault.generateHexSecret(byteCount: 16)
        fdLock.lock()
        self.serverGeneration &+= 1
        let gen = self.serverGeneration
        self.stopped = false
        self.listenFD = fd
        fdLock.unlock()
        self.isRunning = true
        self.statusMessage = L(
            lang,
            "Открываю тест в \(bName) (ждём результат ~3 с)…",
            "Opening test in \(bName) (waiting ~3s)…"
        )

        let htmlPage = Self.makeTestHtml(expectedIp: expectedIp, resultNonce: resultNonce, lang: lang)
        let stopTimer = DispatchWorkItem { [weak self] in
            guard let self = self, self.isRunning else { return }
            self.statusMessage = L(lang, "Таймаут ожидания браузера (60 с)", "Browser test timed out (60s)")
            self.stop()
        }
        self.cancelWork = stopTimer
        DispatchQueue.main.asyncAfter(deadline: .now() + 60.0, execute: stopTimer)

        queue.async { [weak self] in
            self?.acceptLoop(
                listenFD: fd,
                generation: gen,
                port: port,
                resultNonce: resultNonce,
                htmlPage: htmlPage,
                browserName: bName,
                lang: lang
            )
        }

        let urlStr = "http://127.0.0.1:\(port)/test"
        if let appPath = browser?.appPath {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            task.arguments = ["-a", appPath, urlStr]
            try? task.run()
        } else if let u = URL(string: urlStr) {
            NSWorkspace.shared.open(u)
        }
    }

    func stop() {
        cancelWork?.cancel()
        cancelWork = nil
        fdLock.lock()
        serverGeneration &+= 1
        stopped = true
        let fd = listenFD
        listenFD = -1
        fdLock.unlock()
        if fd >= 0 {
            Darwin.shutdown(fd, SHUT_RDWR)
            let closeBlock: () -> Void = {
                _ = Darwin.close(fd)
            }
            if DispatchQueue.getSpecific(key: queueKey) != nil {
                closeBlock()
            } else {
                queue.sync(execute: closeBlock)
            }
        }
        if Thread.isMainThread {
            isRunning = false
        } else {
            DispatchQueue.main.async { self.isRunning = false }
        }
    }

    private func acceptLoop(
        listenFD fd: Int32,
        generation: UInt64,
        port: Int,
        resultNonce: String,
        htmlPage: String,
        browserName: String,
        lang: AppLang
    ) {
        while true {
            fdLock.lock()
            let active = (!stopped && listenFD == fd && serverGeneration == generation)
            fdLock.unlock()
            guard active else { break }

            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let pr = Darwin.poll(&pfd, 1, 100)
            if pr < 0 {
                if errno == EINTR { continue }
                break
            }
            if pr == 0 { continue }

            fdLock.lock()
            let stillActive = (!stopped && listenFD == fd && serverGeneration == generation)
            fdLock.unlock()
            guard stillActive else { break }

            var cliAddr = sockaddr_in()
            var cliLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let client = withUnsafeMutablePointer(to: &cliAddr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.accept(fd, $0, &cliLen)
                }
            }
            if client < 0 {
                if errno == EINTR || errno == EAGAIN || errno == EWOULDBLOCK || errno == ECONNABORTED {
                    continue
                }
                break
            }
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                defer { Darwin.close(client) }
                self?.handleClient(
                    client,
                    port: port,
                    resultNonce: resultNonce,
                    htmlPage: htmlPage,
                    browserName: browserName,
                    lang: lang
                )
            }
        }
    }

    private func readFullHttpRequest(from client: Int32) -> Data {
        var accumulated = Data()
        var chunk = [UInt8](repeating: 0, count: 8192)
        var headerEndIndex: Int? = nil
        var expectedBodyLen = 0
        let sep = Data([13, 10, 13, 10]) // \r\n\r\n

        while accumulated.count < 131_072 {
            let n = Darwin.recv(client, &chunk, chunk.count, 0)
            if n < 0 {
                if errno == EINTR { continue }
                break
            }
            if n == 0 { break }
            accumulated.append(contentsOf: chunk[0..<n])

            if headerEndIndex == nil, let r = accumulated.range(of: sep) {
                headerEndIndex = r.upperBound
                if let hdrStr = String(data: accumulated[..<r.lowerBound], encoding: .utf8) {
                    for line in hdrStr.components(separatedBy: "\r\n") {
                        let lower = line.lowercased()
                        if lower.hasPrefix("content-length:") {
                            let val = line.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)
                            expectedBodyLen = Int(val) ?? 0
                        }
                    }
                }
            }
            if let bodyStart = headerEndIndex, accumulated.count - bodyStart >= expectedBodyLen {
                break
            }
        }
        return accumulated
    }

    private func sendAll(_ client: Int32, bytes: UnsafeRawPointer, count: Int) {
        var sent = 0
        while sent < count {
            let n = Darwin.send(client, bytes.advanced(by: sent), count - sent, 0)
            if n < 0 {
                if errno == EINTR { continue }
                break
            }
            if n == 0 { break }
            sent += n
        }
    }

    private func handleClient(
        _ client: Int32,
        port: Int,
        resultNonce: String,
        htmlPage: String,
        browserName: String,
        lang: AppLang
    ) {
        var noSig: Int32 = 1
        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &noSig, socklen_t(MemoryLayout<Int32>.size))
        var tv = timeval(tv_sec: 4, tv_usec: 0)
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        let reqData = readFullHttpRequest(from: client)
        guard !reqData.isEmpty else { return }
        let raw = String(data: reqData, encoding: .utf8) ?? ""
        let hdrBodySep = raw.range(of: "\r\n\r\n")
        let headStr = hdrBodySep.map { String(raw[..<$0.lowerBound]) } ?? raw
        let headerLines = headStr.components(separatedBy: "\r\n")
        let firstLine = headerLines.first ?? ""
        var headers: [String: String] = [:]
        for line in headerLines.dropFirst() {
            if let colon = line.firstIndex(of: ":") {
                let k = String(line[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
                let v = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
                headers[k] = v
            }
        }
        let hostHeader = (headers["host"] ?? "").lowercased()
        let allowedHosts: Set<String> = ["127.0.0.1:\(port)", "localhost:\(port)", "127.0.0.1", "localhost"]
        let hostOk = allowedHosts.contains(hostHeader)

        if firstLine.hasPrefix("GET /test") || firstLine.hasPrefix("GET / ") {
            let bodyData = Data(htmlPage.utf8)
            let resp = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(bodyData.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
            let hdrData = Data(resp.utf8)
            hdrData.withUnsafeBytes { if let b = $0.baseAddress { sendAll(client, bytes: b, count: hdrData.count) } }
            bodyData.withUnsafeBytes { if let b = $0.baseAddress { sendAll(client, bytes: b, count: bodyData.count) } }
        } else if firstLine.hasPrefix("GET /icon.png") || firstLine.hasPrefix("GET /favicon.ico") {
            let iconBytes = Self.shieldIconData
            let resp = "HTTP/1.1 200 OK\r\nContent-Type: image/png\r\nContent-Length: \(iconBytes.count)\r\nCache-Control: public, max-age=3600\r\nConnection: close\r\n\r\n"
            let hdrData = Data(resp.utf8)
            hdrData.withUnsafeBytes { if let b = $0.baseAddress { sendAll(client, bytes: b, count: hdrData.count) } }
            iconBytes.withUnsafeBytes { if let b = $0.baseAddress, !iconBytes.isEmpty { sendAll(client, bytes: b, count: iconBytes.count) } }
        } else if firstLine.hasPrefix("POST /result") {
            let originHeader = (headers["origin"] ?? "").lowercased()
            let allowedOrigins: Set<String> = ["http://127.0.0.1:\(port)", "http://localhost:\(port)"]
            let originOk = !originHeader.isEmpty && allowedOrigins.contains(originHeader)
            let body = hdrBodySep.map { String(raw[$0.upperBound...]) } ?? ""
            let parsedDict = body.data(using: .utf8).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            let hdrToken = headers["x-shytokryto-token"] ?? ""
            let bodyToken = (parsedDict?["token"] as? String) ?? ""
            let tokenOk = !resultNonce.isEmpty && (hdrToken == resultNonce || bodyToken == resultNonce)

            guard hostOk, originOk, tokenOk else {
                let errBody = "{\"ok\":false,\"error\":\"forbidden\"}"
                let resp = "HTTP/1.1 403 Forbidden\r\nContent-Type: application/json\r\nContent-Length: \(errBody.utf8.count)\r\nConnection: close\r\n\r\n\(errBody)"
                let rData = Data(resp.utf8)
                rData.withUnsafeBytes { if let b = $0.baseAddress { sendAll(client, bytes: b, count: rData.count) } }
                return
            }

            if let dict = parsedDict {
                var rep = BrowserTestReport()
                rep.browserName = browserName
                rep.timestamp = Date()
                rep.ipv4 = (dict["ipv4"] as? String) ?? ""
                rep.ipv6Blocked = (dict["ipv6Blocked"] as? Bool) ?? true
                rep.ipv6Address = (dict["ipv6Address"] as? String) ?? ""
                rep.webrtcLeaked = (dict["webrtcLeaked"] as? Bool) ?? false
                rep.webrtcIps = (dict["webrtcIps"] as? [String]) ?? []
                rep.timezone = (dict["timezone"] as? String) ?? ""
                rep.geoBlocked = (dict["geoBlocked"] as? Bool) ?? true
                rep.geoDetail = (dict["geoDetail"] as? String) ?? ""
                rep.userAgent = (dict["userAgent"] as? String) ?? ""
                DispatchQueue.main.async {
                    self.lastReport = rep
                    self.statusMessage = L(lang, "Тест завершён (\(browserName))", "Test finished (\(browserName))")
                    self.onFinished?(rep)
                    self.stop()
                }
            }
            let okBody = "{\"ok\":true}"
            let resp = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(okBody.utf8.count)\r\nConnection: close\r\n\r\n\(okBody)"
            let rData = Data(resp.utf8)
            rData.withUnsafeBytes { if let b = $0.baseAddress { sendAll(client, bytes: b, count: rData.count) } }
        } else {
            let resp = "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
            let rData = Data(resp.utf8)
            rData.withUnsafeBytes { if let b = $0.baseAddress { sendAll(client, bytes: b, count: rData.count) } }
        }
    }

    private static func makeTestHtml(expectedIp: String, resultNonce: String, lang: AppLang = .ru) -> String {
        let heading = L(lang, "Тест приватности", "Privacy Check")
        let runningBadge = L(lang, "Проверка соединения…", "Checking connection…")
        let runningTxt = L(lang, "Сверяю IPv4, IPv6, WebRTC, TimeZone и Geolocation", "Verifying IPv4, IPv6, WebRTC, TimeZone & Geolocation")
        let passBadge = L(lang, "Защита активна", "Protection Active")
        let warnBadge = L(lang, "Требуется внимание", "Attention Needed")
        let doneTxt = L(lang, "Отчёт передан в приложение shytokryto — вкладку можно закрыть.", "Report sent to shytokryto — you can close this tab.")
        let blockedOk = L(lang, "Заблокирован", "Blocked")
        let noLeakOk = L(lang, "Утечки нет", "No leak")
        let leakPrefix = L(lang, "Утечка: ", "Leak: ")
        let appVer = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.1"
        let safeExpectedIp = expectedIp
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "'", with: "\\'")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "<", with: "\\u003c")
            .replacingOccurrences(of: ">", with: "\\u003e")
            .replacingOccurrences(of: "&", with: "\\u0026")
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\u{2028}", with: "")
            .replacingOccurrences(of: "\u{2029}", with: "")

        return """
<!DOCTYPE html>
<html lang="\(lang.rawValue)">
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width,initial-scale=1" />
<link rel="icon" type="image/png" href="/icon.png" />
<title>shytokryto · \(heading)</title>
<style>
  *, *::before, *::after { box-sizing: border-box; }
  :root {
    --bg: #ffffff;
    --card-bg: #f5f5f7;
    --card-border: rgba(0, 0, 0, 0.06);
    --text-primary: #1d1d1f;
    --text-secondary: #86868b;
    --text-tertiary: #aeaeb2;
    --divider: rgba(60, 60, 67, 0.09);
    --pill-neutral-bg: #f5f5f7;
    --pill-ok-bg: rgba(52, 199, 89, 0.13);
    --pill-bad-bg: rgba(255, 59, 48, 0.13);
    --ok: #248a3d;
    --bad: #d70015;
  }
  html, body {
    height: 100%;
    margin: 0;
    background: var(--bg);
    color: var(--text-primary);
    font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "SF Pro Display", "Helvetica Neue", sans-serif;
    -webkit-font-smoothing: antialiased;
  }
  body {
    min-height: 100vh;
    display: flex;
    align-items: center;
    justify-content: center;
    padding: 24px 16px;
  }
  main.shell {
    width: 100%;
    max-width: 360px;
    margin: 0 auto;
    display: flex;
    flex-direction: column;
    align-items: center;
    justify-content: center;
    text-align: center;
  }
  .brand-icon {
    width: 84px;
    height: 84px;
    object-fit: contain;
    margin-bottom: 12px;
    user-select: none;
    -webkit-user-drag: none;
  }
  h1 {
    font-size: 20px;
    line-height: 1.2;
    font-weight: 600;
    letter-spacing: -0.022em;
    margin: 0 0 10px;
  }
  .status-pill {
    display: inline-flex;
    align-items: center;
    gap: 7px;
    max-width: 100%;
    padding: 5px 12px;
    border-radius: 999px;
    font-size: 12.5px;
    font-weight: 500;
    background: var(--pill-neutral-bg);
    color: var(--text-secondary);
    margin-bottom: 10px;
    transition: background 0.22s ease, color 0.22s ease;
  }
  .status-pill.ok {
    background: var(--pill-ok-bg);
    color: var(--ok);
  }
  .status-pill.bad {
    background: var(--pill-bad-bg);
    color: var(--bad);
  }
  .spinner {
    width: 12px;
    height: 12px;
    border: 1.8px solid currentColor;
    border-right-color: transparent;
    border-radius: 50%;
    animation: spin 0.7s linear infinite;
    flex-shrink: 0;
  }
  .dot {
    width: 7px;
    height: 7px;
    border-radius: 50%;
    background: currentColor;
    flex-shrink: 0;
  }
  @keyframes spin { to { transform: rotate(360deg); } }
  .sub {
    font-size: 13px;
    line-height: 1.42;
    color: var(--text-secondary);
    margin: 0 0 18px;
    width: 100%;
  }
  .card {
    width: 100%;
    background: var(--card-bg);
    border: 1px solid var(--card-border);
    border-radius: 14px;
    box-shadow: none;
    padding: 2px 15px;
    opacity: 0;
    transform: translateY(4px);
    transition: opacity 0.24s ease, transform 0.24s ease;
  }
  .card.visible {
    opacity: 1;
    transform: translateY(0);
  }
  .row {
    display: flex;
    justify-content: space-between;
    align-items: center;
    gap: 12px;
    padding: 11px 0;
    border-top: 1px solid var(--divider);
    font-size: 13px;
    line-height: 1.3;
    text-align: left;
  }
  .row:first-child { border-top: none; }
  .key {
    color: var(--text-secondary);
    font-weight: 400;
    flex-shrink: 0;
  }
  .val {
    font-variant-numeric: tabular-nums;
    font-weight: 500;
    text-align: right;
    overflow-wrap: anywhere;
  }
  .val.ok { color: var(--ok); }
  .val.bad { color: var(--bad); }
  .footer {
    margin-top: 14px;
    font-size: 11px;
    letter-spacing: 0.01em;
    color: var(--text-tertiary);
  }
</style>
</head>
<body>
<main class="shell">
  <img src="/icon.png" class="brand-icon" width="84" height="84" alt="shytokryto" />
  <h1>\(heading)</h1>
  <div id="pill" class="status-pill"><span class="spinner"></span><span id="pill-text">\(runningBadge)</span></div>
  <p id="st" class="sub">\(runningTxt)</p>
  <section id="rows" class="card" aria-live="polite"></section>
  <div class="footer">shytokryto · v\(appVer)</div>
</main>
<script>
(async () => {
  const fetchTimeout = async (url, ms = 3500) => {
    const c = new AbortController();
    const t = setTimeout(() => c.abort(), ms);
    try { const r = await fetch(url, { signal: c.signal, cache: 'no-store' }); return (await r.text()).trim(); }
    catch { return ''; } finally { clearTimeout(t); }
  };

  const ipv4 = await fetchTimeout('https://api4.ipify.org') || await fetchTimeout('https://ipv4.icanhazip.com');
  const ipv6Raw = await fetchTimeout('https://api6.ipify.org', 2500);
  const ipv6Blocked = !ipv6Raw || !ipv6Raw.includes(':');

  const isIgnoredIceIp = (raw) => {
    const ip = (raw || '').trim().toLowerCase();
    if (!ip || ip.startsWith('0.') || ip.startsWith('127.')) return true;
    if (ip === '::1' || ip === '0:0:0:0:0:0:0:1' || ip.startsWith('fe80:')) return true;
    if (ip === '172.19.0.0' || ip === '172.19.0.1' || ip === '172.19.0.2' || ip === '172.19.0.3') return true;
    if (ip.startsWith('198.18.') || ip.startsWith('198.19.')) return true;
    return false;
  };
  const webrtcIps = await new Promise((resolve) => {
    const ips = new Set();
    try {
      const pc = new RTCPeerConnection({ iceServers: [{ urls: 'stun:stun.l.google.com:19302' }] });
      pc.createDataChannel('chk');
      pc.onicecandidate = (e) => {
        if (!e || !e.candidate || !e.candidate.candidate) return;
        const rawCand = String(e.candidate.candidate);
        const body = rawCand.startsWith('a=') ? rawCand.slice(2) : rawCand;
        const parts = body.trim().split(/\\s+/);
        if (parts.length < 6 || !parts[0].startsWith('candidate:')) return;
        const candidates = [parts[4]];
        const raddrIdx = parts.indexOf('raddr');
        if (raddrIdx !== -1 && raddrIdx + 1 < parts.length) {
          candidates.push(parts[raddrIdx + 1]);
        }
        for (const candIpRaw of candidates) {
          const ip = (candIpRaw || '').trim();
          if (!ip || ip.endsWith('.local')) continue;
          const isV4 = /^(?:\\d{1,3}\\.){3}\\d{1,3}$/.test(ip) && ip.split('.').every(o => Number(o) <= 255);
          const isV6 = ip.includes(':') && /^[0-9a-f:]+$/i.test(ip);
          if ((isV4 || isV6) && !isIgnoredIceIp(ip)) ips.add(ip);
        }
      };
      pc.createOffer().then(o => pc.setLocalDescription(o)).catch(() => {});
      setTimeout(() => { try { pc.close(); } catch {} resolve([...ips]); }, 2200);
    } catch { resolve([]); }
  });
  const refIp = ('\(safeExpectedIp)'.trim() || (ipv4 || '').trim());
  const webrtcLeaked = refIp ? webrtcIps.some(ip => ip !== refIp) : false;

  const timezone = Intl.DateTimeFormat().resolvedOptions().timeZone || '';

  let geoBlocked = true, geoDetail = 'denied';
  try {
    if (navigator.permissions) {
      const perm = await navigator.permissions.query({ name: 'geolocation' });
      geoDetail = perm.state;
      geoBlocked = (perm.state === 'denied');
    }
  } catch { geoDetail = 'blocked'; }

  const escapeHtml = (s) => String(s ?? '')
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');

  const payload = { token: '\(resultNonce)', ipv4, ipv6Blocked, ipv6Address: ipv6Raw, webrtcLeaked, webrtcIps, timezone, geoBlocked, geoDetail, userAgent: navigator.userAgent };
  const rows = [
    ['IPv4', ipv4 || '—', !!ipv4],
    ['IPv6', ipv6Blocked ? '\(blockedOk)' : ('\(leakPrefix)' + ipv6Raw), ipv6Blocked],
    ['WebRTC ICE', webrtcLeaked ? ('\(leakPrefix)' + webrtcIps.join(', ')) : '\(noLeakOk)', !webrtcLeaked],
    ['TimeZone', timezone || '—', !!timezone],
    ['Geolocation', geoBlocked ? '\(blockedOk)' : geoDetail, geoBlocked]
  ];
  const allGood = !!ipv4 && ipv6Blocked && !webrtcLeaked && geoBlocked;
  const pillEl = document.getElementById('pill');
  pillEl.className = 'status-pill ' + (allGood ? 'ok' : 'bad');
  pillEl.innerHTML = `<span class="dot"></span><span>${escapeHtml(allGood ? '\(passBadge)' : '\(warnBadge)')}</span>`;

  const rowsEl = document.getElementById('rows');
  rowsEl.innerHTML = rows.map(([k, v, ok]) =>
    `<div class="row"><span class="key">${escapeHtml(k)}</span><span class="val ${ok ? 'ok' : 'bad'}">${escapeHtml(v)}</span></div>`
  ).join('');
  rowsEl.classList.add('visible');

  try {
    await fetch('/result', { method: 'POST', headers: { 'Content-Type': 'application/json', 'X-Shytokryto-Token': '\(resultNonce)' }, body: JSON.stringify(payload) });
    document.getElementById('st').textContent = '\(doneTxt)';
  } catch {}
})();
</script>
</body>
</html>
"""
    }
}

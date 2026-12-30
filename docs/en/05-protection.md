# Three-Layer Mac Defense, Strict Lockdown Kill Switch & Updates

macOS protection spans three independent system layers backed by `SecretsVault` encryption, Bearer-authenticated controller APIs, and zero-leak application self-updates.

## Three-Layer Defense & Kill Switch State Machine

```mermaid
flowchart TD
    L3["Layer 3 · LuLu Firewall<br/>Per-application outbound socket inspection and process control on macOS"]:::green --> L2["Layer 2 · Strict Lockdown pf Kill Switch (anchor com.apple/shytokryto)<br/>• Event-driven route -n monitor (~50ms, 0 idle forks, pfctl -E / -X)<br/>• VPN On + KS On → active tunnel (rules + DIRECT work; non-root LAN DNS 53/853 blocked)<br/>• VPN Off + KS On or core drop → Blocked · Offline (strict lockdown; only lo0, LAN/AirDrop, DHCP)<br/>• VPN Off + KS Off (or Pause 5m) → pure DIRECT via ISP + Fake-IP DNS flushed"]:::amber
    L2 --> L1["Layer 1 · Headless Core Daemon (local.shytokryto.core · mihomo / sing-box)<br/>• Passwordless control & DNS flush via desired.json (flushDnsNonce) and wakeup.pipe FIFO + log cap ≤ 5 MB<br/>• Locked 127.0.0.1:9090 API: 256-bit Bearer auth + strict CORS http://127.0.0.1<br/>• Fail-closed reject guard in VPN-Only mode when 0 nodes are available"]:::accent
```

## Three States of the Strict Lockdown Kill Switch

The `pfctl -a com.apple/shytokryto` anchor stays isolated from macOS's built-in firewall, Docker, and AirDrop (global `pfctl -d` is never invoked):

| State | Status & Network on Mac | What `pf` / System Permits | How to Transition |
| --- | --- | --- | --- |
| **VPN On + Kill Switch On** | Tunnel active (`utun` up) | All traffic routed per engine rules, including explicit `DIRECT` rules (unless forbidden by profile); non-root LAN/ULA DNS (`{ 53, 853 }`) blocked | Default steady-state with `VPN` and `Kill Switch` ON |
| **VPN Off + Kill Switch On** *(or unexpected core crash)* | `Blocked · Offline` (red) | `block return out quick all` blocks external traffic and flushes external states (`-k`); only `lo0`, LAN/AirDrop (`10/8`, `172.16/12`, `192.168/16`, `169.254/16`, `224/4` minus DNS `{ 53, 853 }`), and DHCP (`67/68`, `546/547`) pass | Turn `VPN` back ON (`shytokryto on`) or disable both (`shytokryto off --all`) |
| **VPN Off + Kill Switch Off** *(or 5-min Captive Wi‑Fi pause)* | Pure `DIRECT` via ISP | `com.apple/shytokryto` anchor cleared (`pfctl -X`); Fake-IP DNS cache automatically flushed | **Turn Off All**, toggle `Kill Switch` OFF, or `shytokryto captive on` |

## Encrypted `SecretsVault` & `127.0.0.1:9090` API Hardening

- **AES-256-GCM Secret Vault:** all credentials (`uuid`, `publicKey`, `shortId`, `hy2Password`, `subUrlsById`, per-profile `remoteSubTokensByProfileId`, `3x-ui` path/credentials, `clashApiSecret`, `githubUpdateToken`, `remoteSingBoxUrl`) live in `~/Library/Application Support/shytokryto/secrets.vault` (`flock`-synchronized via `secrets.lock`) encrypted with `~/.config/shytokryto/vault.key` (`0600` in a `0700` dir), paired with a strict `0600` `secrets_runtime.json` mirror for the headless CLI and root daemon.
- **Zero Plaintext Secrets in `config_state.json`:** keeps ad-hoc rebuilt macOS binaries free from repetitive macOS Keychain ACL prompts.
- **Clash API Protection:** `127.0.0.1:9090` requires `Authorization: Bearer <clashApiSecret>` and locks CORS (`access_control_allow_origin: ["http://127.0.0.1"]`, `allow_private_network: false`), blocking browser CSRF or DNS rebinding attacks.
- **Touch ID Access Lock:** enabled by default; guards secrets, rules, VPS controls, backup export/import, and App Update repository/token settings (configurable in **Settings** after Touch ID verification).
- **Privacy-Hardened Local Logs & Drift Detection (`diag`):** desktop and mobile cores (`mihomo` and `sing-box`) log errors only (`log-level: error`) and keep Fake-IP strictly in RAM (`store-fake-ip: false` / `store_fakeip: false`), `shytokryto-cored.sh` enforces `umask 077` and `0600` permissions on `/var/db/shytokryto/cache.db`, and **Settings → Background Daemons → Local Mac Logs** lets you reveal logs in Finder or truncate them passwordlessly via `clearLogNonce` (also cleaned automatically during Reset/Uninstall alongside disconnecting all MCP clients). `shytokryto diag --json` verifies SHA-256 hashes of the 5 root daemons, `healthcheck` LaunchAgent, and VPS scripts, while app updates atomically sync all 10 runtime support files, the POSIX Python-resolving wrapper `~/.local/bin/shytokryto`, and `cli.py migrate`.

## Subscription & Clean Rule-Set Resilience

- **Multi-Sub Retries & Fallback Cache:** if a provider host is blocked, `subgen` retries through the active local tunnel (`127.0.0.1:7890`), preserves the last verified `provider_cache.json`, and tracks `Subscription-Userinfo` quota/expiry.
- **Clean Rule-Sets (`cli/rules_sync.py`):** compiles `.mrs` / `.srs` / `.yaml` lists with embedded offline baselines (`ru-blocked`, `by-blocked`, `by-domains`, `az-blocked`, `az-domains`), while the background LaunchAgent (`local.shytokryto.healthcheck` / `shytokryto bg-check`) checks rules, subscriptions, VPS telemetry, and updates every 30 minutes.

## GitHub Releases Self-Updater (`AppUpdater`), Homebrew Cask & Formula Pinning

- **Built-in AppUpdater & macOS TCC Signing:** checks public or private GitHub Releases (via `gh auth login` or a Read-Only PAT stored in `SecretsVault`), enforces **fail-closed `SHA256SUMS`** verification (aborting if missing or mismatched, alongside optional `Ed25519` signature and `codesign --verify`), snapshots config, runs `shytokryto migrate`, and swaps `shytokryto.app` atomically **without dropping the active tunnel or Kill Switch**. `scripts/build.py` bundles localized `NSLocalNetworkUsageDescription` (`en.lproj` / `ru.lproj`) and supports a persistent `SHYTOKRYTO_CODESIGN_ID` certificate so macOS TCC grants (notifications, Local Network) survive rebuilds cleanly; by macOS security design, third-party `LuLu` System Extension approval still happens in macOS System Settings.
- **Homebrew Cask & Update Locks:** installable via Universal `.dmg` (`arm64` + `x86_64`) and `Casks/shytokryto.rb`; `sing-box`, `mihomo`, and `lulu` are locked via `brew pin` and `HOMEBREW_FORBIDDEN_*` so external `brew upgrade` never interrupts networking. Missing components can be installed directly from GitHub Releases with SHA-256 verification (even without Homebrew/`mise`), and safe updates run in **Settings → Component Updates** or via `shytokryto updates` / `shytokryto update <app|sing-box|mihomo|lulu|rules_sync|deps|all>`. Running **Settings → Uninstall shytokryto from Mac** (`shytokryto uninstall`) automatically clears those locks (`brew unpin sing-box mihomo` and strips `HOMEBREW_FORBIDDEN_*` from `~/.zshrc`) while leaving your VPS completely intact.

// Copyright (c) 2026 twelve-months
// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0

import Cocoa
import SwiftUI
import UserNotifications

// MARK: - 5. VPS Server Read-Only Inspector, SSH Sync & Maintenance
struct VPSMonitorAndKeysView: View {
    @ObservedObject var model: AppState
    @ObservedObject var vps: VPSMonitor
    @ObservedObject var store: ConfigStore
    @State private var customDomainDraft: String = ""
    @State private var sshTargetDraft: String = ""
    @State private var sshKeyDraft: String = ""
    @State private var showConnectionEditor: Bool = false
    @State private var showSniEditor: Bool = false
    @State private var selectedForeignSniDraft: String = "www.microsoft.com"
    @State private var customForeignSniDraft: String = ""
    @State private var selectedFallbackSniDraft: String = "dl.google.com"
    @State private var sniDraftsHydrated: Bool = false
    @State private var selfSniDraft: Bool = true

    private var usesCustomSni: Bool {
        store.config.selfSniEnabled && !VPSMonitor.isForeignOrMissingSni(store.config.effectiveServerName, serverIp: store.config.serverIp)
    }

    private func runVpsIssueAction(_ kind: VPSIssueActionKind) {
        switch kind {
        case .updateStack:
            vps.updateServerStackOnVPS(configStore: store, appState: model, cleanOnly: false)
        case .cleanDisk:
            vps.updateServerStackOnVPS(configStore: store, appState: model, cleanOnly: true)
        case .rebootVps:
            vps.safeRebootVPS(configStore: store, appState: model, alreadyConfirmed: false)
        case .openVpsTab:
            break
        }
    }

    private func serviceBadgeRow(icon: String, name: String, subtitle: String, ok: Bool) -> some View {
        CardRow {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 20)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                        .font(.body)
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        } trailing: {
            Image(systemName: ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                .font(.system(size: 14))
                .foregroundStyle(ok ? StatusPalette.green : StatusPalette.red)
        }
    }

    private func metricBadgeRow(icon: String, title: String, value: String, statusIcon: String? = nil, statusColor: Color = .secondary) -> some View {
        CardRow {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 20)
                Text(title)
                    .font(.body)
            }
        } trailing: {
            HStack(spacing: 8) {
                Text(value)
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                if let si = statusIcon {
                    Image(systemName: si)
                        .font(.system(size: 14))
                        .foregroundStyle(statusColor)
                }
            }
        }
    }

    var body: some View {
        let vpsIssues = model.hasPhysicalNetwork ? vps.activePersistentIssues(config: store.config, lang: model.lang) : []
        let healthSnap = vps.currentHealth(for: store.config)
        let busySsh = vps.isSyncingKeys || vps.isCheckingHealth || vps.isUpdatingStack || vps.isRebootingVPS || vps.isApplyingLogging || vps.isRotatingKeys || vps.isCleaningRemoteProfiles || model.isEngineLocked || vps.resolvedSshTarget(config: store.config).isEmpty

        Form {
            if !model.hasPhysicalNetwork || (model.apiConnected && model.isVpsCompletelyUnreachable) || !vpsIssues.isEmpty {
                Section {
                    if !model.hasPhysicalNetwork {
                        CardRow {
                            HStack(alignment: .center, spacing: 10) {
                                Image(systemName: "wifi.slash")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(StatusPalette.amber)
                                    .frame(width: 22)
                                StatusRowLabel(
                                    title: model.tr("Нет подключения к Wi‑Fi или Ethernet", "No Wi‑Fi or Ethernet Connection"),
                                    subtitle: model.tr(
                                        "Проверка SSH и управление VPS станут доступны сразу после возврата интернета. Защита от утечек активна.",
                                        "SSH inspection and VPS controls resume automatically once your network returns. Leak protection stays active."
                                    )
                                )
                            }
                        }
                    }

                    if model.hasPhysicalNetwork && model.apiConnected && model.isVpsCompletelyUnreachable && !vps.isUpdatingStack && !vps.isRebootingVPS && !vps.isProvisioningVPS {
                        CardRow {
                            HStack(alignment: .center, spacing: 10) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(StatusPalette.red)
                                    .frame(width: 22)
                                StatusRowLabel(
                                    title: model.tr("Туннельные порты VPS не отвечают", "VPS Tunnel Transports Unreachable"),
                                    subtitle: model.tr(
                                        "Антифрод блокирует сброс трафика на чужой IP или в открытую сеть. Нажми «Поднять стек» для перезапуска служб по SSH или «Перезагрузить VPS».",
                                        "Anti-fraud prevents leaking onto shared or ISP IPs. Click “Repair Stack” to restart daemons over SSH or “Reboot VPS”."
                                    )
                                )
                            }
                        } trailing: {
                            HStack(spacing: 6) {
                                Button(model.tr("Поднять стек", "Repair Stack")) {
                                    vps.updateServerStackOnVPS(configStore: store, appState: model, cleanOnly: false)
                                }
                                .disabled(busySsh)

                                Button(model.tr("Перезагрузить", "Reboot")) {
                                    vps.safeRebootVPS(configStore: store, appState: model, alreadyConfirmed: false)
                                }
                                .disabled(busySsh)
                            }
                        }
                    }

                    ForEach(vpsIssues) { issue in
                        CardRow {
                            HStack(alignment: .center, spacing: 10) {
                                Image(systemName: issue.icon)
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(issue.severity == "err" ? StatusPalette.red : StatusPalette.amber)
                                    .frame(width: 22)
                                StatusRowLabel(
                                    title: issue.title,
                                    subtitle: issue.detail
                                )
                            }
                        } trailing: {
                            Button(issue.actionLabel) {
                                runVpsIssueAction(issue.actionKind)
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(busySsh)
                        }
                    }
                } header: {
                    SectionHeaderText(model.tr("Требует действия · блок скроется после устранения причины", "Action Needed · Clears Automatically When Resolved"))
                }
            }

            Section {
                let sshAuth = VPSMonitor.describeEffectiveSshAuth(
                    sshTarget: store.config.sshTarget,
                    explicitKeyPath: store.config.sshKeyPath,
                    lang: model.lang
                )
                readOnlyCopyRow(
                    model.tr("SSH-адрес", "SSH Host"),
                    value: store.config.sshTarget,
                    info: model.tr(
                        "При подключении сервера по IP приложение автоматически создаёт удобный алиас в ~/.ssh/config (например, vps-de), чтобы к серверу можно было обращаться короткой командой в Терминале.",
                        "When connecting a server by IP, shytokryto automatically writes an alias in ~/.ssh/config (e.g. vps-de) for quick Terminal access."
                    )
                )
                readOnlyCopyRow(
                    model.tr("Локальный SSH-ключ", "Local SSH Key"),
                    value: sshAuth.displayValue,
                    info: sshAuth.infoDetail
                )

                CardRow {
                    StatusRowLabel(
                        title: model.tr("Параметры SSH-подключения", "SSH Connection Parameters"),
                        subtitle: model.tr(
                            "Редактирование SSH-адреса и пути к ключу (логин и пароль 3x-ui подтягиваются по SSH для Auto-SSO).",
                            "Edit SSH host and key path (3x-ui Auto-SSO credentials are fetched automatically over SSH)."
                        )
                    )
                } trailing: {
                    Button(showConnectionEditor ? model.tr("Скрыть", "Hide") : model.tr("Изменить", "Edit")) {
                        withAnimation(.snappy(duration: 0.2)) { showConnectionEditor.toggle() }
                    }
                    .fixedSize()
                }

                if showConnectionEditor {
                    CardRow {
                        Text(model.tr("Новый SSH-адрес", "SSH Address"))
                    } trailing: {
                        TextField("", text: $sshTargetDraft, prompt: Text("root@203.0.113.10"))
                            .textFieldStyle(.plain)
                            .lineLimit(1)
                            .multilineTextAlignment(.trailing)
                            .frame(minWidth: 210, maxWidth: 320)
                    }

                    CardRow {
                        Text(model.tr("Путь к SSH-ключу", "SSH Key Path"))
                    } trailing: {
                        TextField("", text: $sshKeyDraft, prompt: Text(sshAuth.promptPlaceholder))
                            .textFieldStyle(.plain)
                            .lineLimit(1)
                            .multilineTextAlignment(.trailing)
                            .frame(minWidth: 210, maxWidth: 320)
                    }

                    CardRow {
                        Text(model.tr("Сохранить и подтянуть ключи VPS", "Save & Sync VPS Data"))
                            .foregroundStyle(.secondary)
                            .font(.subheadline)
                    } trailing: {
                        Button(model.tr("Сохранить", "Save")) {
                            vps.updateVpsSshConnection(
                                sshTarget: sshTargetDraft,
                                sshKeyPath: VPSMonitor.normalizePortableSshKeyPath(sshKeyDraft),
                                configStore: store,
                                appState: model
                            ) { ok, msg in
                                model.showToast(msg)
                                if ok { showConnectionEditor = false }
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .fixedSize()
                        .disabled(busySsh || sshTargetDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }

                if let err = vps.lastError {
                    CardRow {
                        StatusRowLabel(
                            title: model.tr("Ошибка SSH", "SSH Error"),
                            subtitle: err
                        )
                    } trailing: {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 15))
                            .foregroundStyle(StatusPalette.red)
                    }
                }
            } header: {
                SectionHeaderText(model.tr("Подключение к серверу", "Server Connection"))
            } footer: {
                SectionFooterText(model.tr(
                    "Управление сервером из Терминала: shytokryto vps status | set | check | update | clean-logs | sync | sni-fallback | clean-other-macs | rotate-keys | clear. Кнопка «Панель 3x-ui» поднимает автовосстанавливающийся SSH-туннель с Auto-SSO.",
                    "Terminal VPS control: shytokryto vps status | set | check | update | clean-logs | sync | sni-fallback | clean-other-macs | rotate-keys | clear. 3x-ui Panel launches a self-healing SSH tunnel with Auto-SSO."
                ))
            }

            Section {
                CardRow {
                    StatusRowLabel(
                        title: model.tr("Диагностика ресурсов и служб VPS", "VPS Health & Service Telemetry"),
                        subtitle: vps.isCheckingHealth
                            ? model.tr("Проверяю CPU, RAM, диск и службы по SSH…", "Checking CPU, RAM, disk & daemons over SSH…")
                            : (healthSnap.map {
                                let ts = VPSMonitor.formatTimestamp($0.fetchedAt)
                                return ts.isEmpty
                                    ? model.tr("Свежий снимок получен.", "Live snapshot loaded.")
                                    : model.tr("Последняя проверка: \(ts)", "Last checked: \(ts)")
                            } ?? model.tr("Нажми «Проверить», чтобы получить живую нагрузку и версии служб.", "Click Check to fetch live load & service versions."))
                    )
                } trailing: {
                    Button {
                        vps.refreshServerHealth(configStore: store, appState: model, checkReleases: true, refreshAptLists: false, silent: false)
                    } label: {
                        HStack(spacing: 5) {
                            if vps.isCheckingHealth { SmallSpinnerView() }
                            Text(model.tr("Проверить", "Check"))
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(busySsh)
                    .fixedSize()
                }

                if let h = healthSnap {
                    let freeGb = String(format: "%.1f", h.diskFreeGb)
                    metricBadgeRow(
                        icon: "cpu",
                        title: model.tr("Процессор (CPU · \(h.cpuCores) vCPU)", "Processor (CPU · \(h.cpuCores) vCPU)"),
                        value: "\(h.cpuLoadPct)% · load \(String(format: "%.2f", h.load1))",
                        statusIcon: h.cpuSustainedPct >= 135 ? "xmark.circle.fill" : (h.cpuLoadPct >= 100 && h.cpuSustainedPct >= 85 ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"),
                        statusColor: h.cpuSustainedPct >= 135 ? StatusPalette.red : (h.cpuLoadPct >= 100 && h.cpuSustainedPct >= 85 ? StatusPalette.amber : StatusPalette.green)
                    )
                    metricBadgeRow(
                        icon: "memorychip",
                        title: model.tr("Память (RAM)", "Memory (RAM)"),
                        value: "\(h.memUsedPct)%",
                        statusIcon: h.memUsedPct >= 95 ? "xmark.circle.fill" : (h.memUsedPct >= 90 ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"),
                        statusColor: h.memUsedPct >= 95 ? StatusPalette.red : (h.memUsedPct >= 90 ? StatusPalette.amber : StatusPalette.green)
                    )
                    metricBadgeRow(
                        icon: "internaldrive",
                        title: model.tr("Диск", "Storage"),
                        value: model.tr("\(h.diskUsedPct)% · свободно \(freeGb) ГБ", "\(h.diskUsedPct)% · \(freeGb) GB free"),
                        statusIcon: h.diskUsedPct >= 92 ? "xmark.circle.fill" : (h.diskUsedPct >= 85 ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"),
                        statusColor: h.diskUsedPct >= 92 ? StatusPalette.red : (h.diskUsedPct >= 85 ? StatusPalette.amber : StatusPalette.green)
                    )

                    serviceBadgeRow(
                        icon: "shippingbox",
                        name: "3x-ui (Xray)",
                        subtitle: h.xuiVersion.isEmpty ? "Xray Reality Vision / XHTTP" : (h.xuiUpdateAvailable ? "\(h.xuiVersion) → \(h.xuiLatestVersion)" : h.xuiVersion),
                        ok: h.svcXuiActive
                    )

                    if usesCustomSni {
                        serviceBadgeRow(
                            icon: "lock.shield",
                            name: "Caddy (Self-SNI & Profiles)",
                            subtitle: h.caddyVersion.isEmpty ? "127.0.0.1:9443" : h.caddyVersion,
                            ok: h.svcCaddyActive
                        )
                        serviceBadgeRow(
                            icon: "bolt.horizontal.circle",
                            name: "Hysteria2 (UDP/QUIC)",
                            subtitle: h.hy2Version.isEmpty ? "443/udp" : (h.hy2UpdateAvailable ? "\(h.hy2Version) → \(h.hy2LatestVersion)" : h.hy2Version),
                            ok: h.svcHy2Active
                        )
                        let subOk = h.svcSubgenActive && !h.subgenFailed && !h.subgenStale
                        let subNote = (h.subgenUpdatedAt ?? 0) > 0
                            ? model.tr("Обновлён: \(VPSMonitor.formatTimestamp(TimeInterval(h.subgenUpdatedAt ?? 0)))", "Updated: \(VPSMonitor.formatTimestamp(TimeInterval(h.subgenUpdatedAt ?? 0)))")
                            : "shytokryto-subgen.timer"
                        serviceBadgeRow(
                            icon: "arrow.triangle.2.circlepath",
                            name: "shytokryto-subgen",
                            subtitle: subNote,
                            ok: subOk
                        )
                    }
                }

                if vps.isRebootingVPS || vps.currentUptimeSeconds != nil {
                    let rebootRec = vps.rebootRecommendation(lang: model.lang)
                    let recIcon: String? = rebootRec.status == "ok"
                        ? "checkmark.circle.fill"
                        : (rebootRec.status == "warn" ? "exclamationmark.triangle.fill" : nil)
                    let recColor: Color? = rebootRec.status == "ok"
                        ? StatusPalette.green
                        : (rebootRec.status == "warn" ? StatusPalette.amber : nil)
                    CardRow {
                        StatusRowLabel(
                            title: model.tr("Аптайм и ядро Linux", "Uptime & Linux Kernel"),
                            subtitle: rebootRec.text,
                            infoMessage: model.tr(
                                "Когда Ubuntu устанавливает обновления безопасности ядра Linux, появляется флаг /var/run/reboot-required. Безопасная перезагрузка из приложения удерживает Kill Switch на Mac, чтобы во время ребута (~45 с) ни один пакет не утёк мимо прокси.",
                                "When Ubuntu installs Linux kernel security patches, /var/run/reboot-required is set. Safe Reboot holds Kill Switch active on your Mac so zero packets leak during the ~45s restart."
                            ),
                            statusIcon: recIcon,
                            statusIconColor: recColor
                        )
                    }
                }
            } header: {
                SectionHeaderText(model.tr("Состояние и службы VPS", "VPS Health & Services"))
            }

            Section {
                if let h = healthSnap, !h.osPrettyName.isEmpty {
                    metricBadgeRow(
                        icon: "terminal",
                        title: h.osPrettyName,
                        value: h.aptUpgradable > 0
                            ? model.tr("+\(h.aptUpgradable) пакетов" + (h.aptSecurity > 0 ? " (sec: \(h.aptSecurity))" : ""), "+\(h.aptUpgradable) apt updates" + (h.aptSecurity > 0 ? " (sec: \(h.aptSecurity))" : ""))
                            : model.tr("Система актуальна", "Up to date"),
                        statusIcon: h.aptSecurity > 0 ? "exclamationmark.triangle.fill" : "checkmark.circle.fill",
                        statusColor: h.aptSecurity > 0 ? StatusPalette.amber : StatusPalette.green
                    )
                }

                CardRow {
                    let hasUpd = healthSnap?.hasAnyUpdates == true
                    StatusRowLabel(
                        title: model.tr("Обновление стека VPS", "Upgrade VPS Stack"),
                        subtitle: vps.isUpdatingStack
                            ? vps.updateStageText
                            : (hasUpd
                                ? model.tr("Доступны обновления компонентов или безопасности на сервере.", "Security or component updates are available on the server.")
                                : model.tr("Все серверные службы и системные пакеты актуальны.", "All server daemons and OS packages are up to date.")),
                        statusIcon: healthSnap == nil ? nil : (hasUpd ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"),
                        statusIconColor: healthSnap == nil ? nil : (hasUpd ? StatusPalette.amber : StatusPalette.green)
                    )
                } trailing: {
                    HStack(spacing: 8) {
                        Button {
                            vps.refreshServerHealth(configStore: store, appState: model, checkReleases: true, refreshAptLists: true, silent: false)
                        } label: {
                            HStack(spacing: 5) {
                                if vps.isCheckingHealth { SmallSpinnerView() }
                                Text(model.tr("Проверить", "Check"))
                            }
                        }
                        .buttonStyle(.bordered)
                        .disabled(busySsh)
                        .fixedSize()

                        Button {
                            vps.updateServerStackOnVPS(configStore: store, appState: model, cleanOnly: false)
                        } label: {
                            HStack(spacing: 5) {
                                if vps.isUpdatingStack { SmallSpinnerView() }
                                Text(model.tr("Обновить", "Update"))
                            }
                        }
                        .buttonStyle(.bordered)
                        .disabled(busySsh)
                        .fixedSize()
                    }
                }
            } header: {
                SectionHeaderText(model.tr("Обновления стека VPS", "VPS Stack Updates"))
            }

            // No-Logs Privacy Policy Section
            Section {
                CardRow {
                    StatusRowLabel(
                        title: model.tr("Журналы на сервере (по умолчанию No-Logs)", "Server Logging (No-Logs by Default)"),
                        subtitle: store.config.vpsLoggingEnabled
                            ? model.tr("Временное логирование включено для отладки (\(store.config.vpsLogRetentionDays) дн.) · отключи после диагностики.", "Temporary debug logging active (\(store.config.vpsLogRetentionDays)d retention) · turn off when finished.")
                            : model.tr("Режим No-Logs активен: Caddy output discard, Xray loglevel=none, journald вакуумирован.", "No-Logs active: Caddy output discard, Xray access/error logs disabled, minimal journald."),
                        statusIcon: store.config.vpsLoggingEnabled ? "exclamationmark.triangle.fill" : "checkmark.shield.fill",
                        statusIconColor: store.config.vpsLoggingEnabled ? StatusPalette.amber : StatusPalette.green
                    )
                } trailing: {
                    NativeTahoeSwitch(
                        isOn: Binding(
                            get: { store.config.vpsLoggingEnabled },
                            set: { nextVal in
                                let retention = [1, 3, 7, 30].contains(store.config.vpsLogRetentionDays) ? store.config.vpsLogRetentionDays : 3
                                vps.applyServerLoggingPolicy(
                                    enabled: nextVal,
                                    retentionDays: retention,
                                    configStore: store,
                                    appState: model
                                ) { _, msg in
                                    model.showToast(msg)
                                }
                            }
                        ),
                        disabled: busySsh
                    )
                }

                if store.config.vpsLoggingEnabled {
                    CardRow {
                        Text(model.tr("Срок хранения логов", "Log Retention"))
                    } trailing: {
                        Picker(selection: Binding(
                            get: { [1, 3, 7, 30].contains(store.config.vpsLogRetentionDays) ? store.config.vpsLogRetentionDays : 3 },
                            set: { days in
                                vps.applyServerLoggingPolicy(
                                    enabled: true,
                                    retentionDays: days,
                                    configStore: store,
                                    appState: model
                                ) { _, msg in
                                    model.showToast(msg)
                                }
                            }
                        )) {
                            ForEach([1, 3, 7, 30], id: \.self) { d in
                                Text(model.tr("\(d) дн.", "\(d)d")).tag(d)
                            }
                        } label: {
                            EmptyView()
                        }
                        .labelsHidden()
                        .fixedSize()
                        .disabled(busySsh)
                    }
                }

                CardRow {
                    StatusRowLabel(
                        title: model.tr("Очистить системные логи и кэш", "Clean Server Logs & Cache"),
                        subtitle: model.tr(
                            "Сбрасывает journald в ноль, обнуляет файлы логов Xray/Caddy/системы и очищает кэш apt на VPS без перезапуска туннеля.",
                            "Purges journald to zero, truncates Xray/Caddy/system log files, and cleans apt cache on your VPS without restarting the tunnel."
                        )
                    )
                } trailing: {
                    Button {
                        vps.updateServerStackOnVPS(configStore: store, appState: model, cleanOnly: true)
                    } label: {
                        HStack(spacing: 5) {
                            if vps.isUpdatingStack { SmallSpinnerView() }
                            Text(model.tr("Очистить логи", "Clean Logs"))
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(busySsh)
                    .fixedSize()
                }
            } header: {
                SectionHeaderText(model.tr("Приватность на сервере · No-Logs", "Server Privacy · No-Logs"))
            }

            let foreignSni = VPSMonitor.isForeignOrMissingSni(store.config.serverName, serverIp: store.config.serverIp)
            let sniSelfEnabled = selfSniDraft
            let fallbackSniOptions: [String] = {
                let curFb = store.config.effectiveFallbackSni.trimmingCharacters(in: .whitespacesAndNewlines)
                var opts = VPSMonitor.curatedForeignSniDomains
                if !curFb.isEmpty && !opts.contains(curFb) {
                    opts.append(curFb)
                }
                return opts
            }()
            Section {
                CardRow {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(model.tr("Собственный домен (Self-SNI)", "Custom Domain (Self-SNI)"))
                                .font(.body.weight(.medium))
                            PeelInfoButton(
                                title: model.tr("Self-SNI vs чужие домены (включая Vercel / Netlify)", "Self-SNI vs Foreign Domains (Vercel / Netlify)"),
                                message: model.tr(
                                    "Self-SNI маскирует твой VPS под реальный HTTPS-сайт на твоём домене с сертификатом Let's Encrypt — это необходимо для Hysteria2 (UDP) и автообновляемого QR-профиля.\n\nПоддомены вроде *.vercel.app или *.netlify.app ставить НЕЛЬЗЯ: их DNS-запись A указывает на чужие CDN-серверы, а не на IP твоего VPS.\n\nЕсли собственного домена нет, отключи Self-SNI — сервер переключится на проверенный чужой TLS 1.3 + H2 домен (Microsoft, Google CDN, Mozilla, AMD).",
                                    "Self-SNI masquerades your VPS behind your own HTTPS website with a Let's Encrypt cert — required for Hysteria2 (UDP) and HTTPS QR auto-updates.\n\nCDN subdomains like *.vercel.app or *.netlify.app CANNOT be used for Self-SNI because their DNS A record points to external CDNs instead of your VPS IP.\n\nIf you don't own a domain, turn Self-SNI OFF to use curated TLS 1.3 + H2 foreign domains (Microsoft, Google CDN, Mozilla, AMD)."
                                )
                            )
                        }
                        Text(sniSelfEnabled
                            ? model.tr("Включён: используется твой домен, Caddy (HTTPS) и Hysteria2.", "Enabled: uses your own domain, Caddy HTTPS, and Hysteria2.")
                            : model.tr("Отключён: используется чужой SNI без домена (Hysteria2 и HTTPS QR недоступны).", "Disabled: foreign Reality SNI active without a custom domain (Hysteria2 & HTTPS QR off).")
                        )
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                } trailing: {
                    NativeTahoeSwitch(
                        isOn: Binding(
                            get: { selfSniDraft },
                            set: { wantSelf in
                                if wantSelf {
                                    selfSniDraft = true
                                    let saved = store.config.savedCustomSniDomain.trimmingCharacters(in: .whitespacesAndNewlines)
                                    if !saved.isEmpty && !VPSMonitor.isForeignOrMissingSni(saved, serverIp: store.config.serverIp) {
                                        customDomainDraft = saved
                                        showSniEditor = true
                                        vps.setSelfSniModeOnVPS(enabled: true, domainOrForeign: saved, configStore: store, appState: model) { ok, msg in
                                            model.showToast(msg)
                                            selfSniDraft = store.config.selfSniEnabled
                                            if ok { showSniEditor = false }
                                        }
                                    } else {
                                        if !saved.isEmpty { customDomainDraft = saved }
                                        showSniEditor = true
                                    }
                                } else {
                                    if !store.config.selfSniEnabled {
                                        selfSniDraft = false
                                        showSniEditor = false
                                        return
                                    }
                                    let fDom = selectedForeignSniDraft == "__custom__"
                                        ? customForeignSniDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                                        : selectedForeignSniDraft
                                    let targetForeign = fDom.isEmpty ? "www.microsoft.com" : fDom
                                    guard confirmDialog(
                                        title: model.tr("Отключить Self-SNI и HTTPS-подписки?", "Disable Self-SNI & HTTPS Subscriptions?"),
                                        message: model.tr(
                                            "Caddy (HTTPS), сертификат Let's Encrypt и Hysteria2 на VPS будут остановлены, а сервер переключится на чужой Reality SNI (\(targetForeign)).\n\nВсе HTTPS QR-ссылки (/sub-<token>/) для телефонов, ТВ и роутеров сразу перестанут работать до повторного включения Self-SNI (останутся только офлайн-экспорты).",
                                            "Caddy HTTPS, Let's Encrypt TLS, and Hysteria2 on your VPS will stop, switching Reality to foreign SNI (\(targetForeign)).\n\nAll HTTPS QR subscription links (/sub-<token>/) for phones, TVs, and routers will stop working immediately until Self-SNI is re-enabled (only offline exports remain)."
                                        ),
                                        confirmTitle: model.tr("Отключить Self-SNI", "Disable Self-SNI"),
                                        cancelTitle: model.tr("Отмена", "Cancel"),
                                        destructive: true
                                    ) else {
                                        selfSniDraft = true
                                        return
                                    }
                                    vps.setSelfSniModeOnVPS(enabled: false, domainOrForeign: targetForeign, configStore: store, appState: model) { _, msg in
                                        model.showToast(msg)
                                        selfSniDraft = store.config.selfSniEnabled
                                    }
                                }
                            }
                        ),
                        disabled: busySsh || vps.isProvisioningVPS
                    )
                }

                if sniSelfEnabled {
                    if foreignSni {
                        CardRow {
                            StatusRowLabel(
                                title: model.tr(
                                    "Пока не привязан свой домен (сейчас \(store.config.effectiveServerName))",
                                    "Own domain not bound yet (using \(store.config.effectiveServerName))"
                                ),
                                subtitle: model.tr(
                                    "Направь запись A своего домена на \(store.config.serverIp.isEmpty ? "IP сервера" : store.config.serverIp) (Cloudflare DNS Only — серое облако), проверь DNS и пропиши на сервере.",
                                    "Point an A record to \(store.config.serverIp.isEmpty ? "your VPS IP" : store.config.serverIp) (Cloudflare DNS Only / grey cloud), check DNS, then apply on server."
                                ),
                                statusIcon: "exclamationmark.triangle.fill",
                                statusIconColor: StatusPalette.amber
                            )
                        }
                    } else {
                        CardRow {
                            StatusRowLabel(
                                title: model.tr("Домен Self-SNI · \(store.config.serverName)", "Self-SNI Domain · \(store.config.serverName)"),
                                subtitle: model.tr(
                                    "Сертификат Let's Encrypt, XHTTP, Hysteria2 и автообновление профилей активны.",
                                    "Let's Encrypt TLS, XHTTP, Hysteria2 backup, and auto-updating profiles active."
                                ),
                                statusIcon: "checkmark.circle.fill",
                                statusIconColor: StatusPalette.green
                            )
                        } trailing: {
                            Button(showSniEditor ? model.tr("Скрыть", "Hide") : model.tr("Изменить домен", "Change Domain")) {
                                if !showSniEditor && customDomainDraft.isEmpty {
                                    customDomainDraft = store.config.serverName
                                }
                                withAnimation(.snappy(duration: 0.2)) { showSniEditor.toggle() }
                            }
                            .fixedSize()
                            .help(model.tr("Изменить домен Self-SNI на сервере", "Change Self-SNI domain on server"))
                        }
                    }

                    if foreignSni || showSniEditor {
                        CardRow {
                            TextField(
                                "",
                                text: $customDomainDraft,
                                prompt: Text(model.tr("Твой домен Self-SNI · например edge.example.com", "Your Self-SNI domain · e.g. edge.example.com"))
                            )
                            .textFieldStyle(.plain)
                            .labelsHidden()
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .onChange(of: customDomainDraft) { _, _ in
                                vps.dnsCheckOk = nil
                                vps.dnsCheckMessage = ""
                            }
                        }

                        CardRow {
                            HStack(alignment: .center, spacing: 6) {
                                if vps.isCheckingDns || vps.isProvisioningVPS {
                                    SmallSpinnerView()
                                } else if let ok = vps.dnsCheckOk {
                                    Image(systemName: ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(ok ? StatusPalette.green : StatusPalette.red)
                                }
                                Text(
                                    vps.isProvisioningVPS
                                        ? vps.statusNote
                                        : (vps.dnsCheckMessage.isEmpty
                                            ? model.tr("Сначала проверь, что запись A уже указывает на сервер.", "Verify that the A record points to your server first.")
                                            : vps.dnsCheckMessage)
                                )
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            }
                        } trailing: {
                            HStack(spacing: 8) {
                                Button(model.tr("Проверить DNS", "Check DNS")) {
                                    vps.verifyCustomSniDns(
                                        domain: customDomainDraft,
                                        expectedServerIp: store.config.serverIp,
                                        lang: model.lang
                                    )
                                }
                                .disabled(vps.isCheckingDns || vps.isProvisioningVPS || customDomainDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                                .help(model.tr("Проверить, что DNS-запись A указывает прямо на IP VPS", "Verify DNS A record points directly to VPS IP"))

                                Button(model.tr("Прописать на сервере", "Apply on Server")) {
                                    vps.provisionOrUpdateDomainOnVPS(
                                        customDomain: customDomainDraft,
                                        configStore: store,
                                        appState: model
                                    ) { ok, msg in
                                        model.showToast(msg)
                                        selfSniDraft = store.config.selfSniEnabled
                                        if ok {
                                            customDomainDraft = ""
                                            showSniEditor = false
                                        }
                                    }
                                }
                                .buttonStyle(.borderedProminent)
                                .disabled(busySsh || vps.dnsCheckOk != true || vps.isProvisioningVPS)
                                .help(model.tr("Выпустить Let's Encrypt и включить Self-SNI на VPS", "Issue Let's Encrypt cert & enable Self-SNI on VPS"))
                            }
                        }
                    }
                } else {
                    CardRow {
                        StatusRowLabel(
                            title: model.tr("Чужой SNI для Reality", "Foreign Reality SNI"),
                            subtitle: model.tr(
                                "Рекомендуемые домены с TLS 1.3 и HTTP/2 без жесткой проверки ASN.",
                                "Curated TLS 1.3 + HTTP/2 domains compatible with Reality fallback."
                            )
                        )
                    } trailing: {
                        HStack(spacing: 8) {
                            Picker("", selection: $selectedForeignSniDraft) {
                                ForEach(VPSMonitor.curatedForeignSniDomains, id: \.self) { dom in
                                    Text(dom).tag(dom)
                                }
                                Text(model.tr("Свой…", "Custom…")).tag("__custom__")
                            }
                            .labelsHidden()
                            .fixedSize()

                            Button(model.tr("Применить", "Apply")) {
                                let chosen = (selectedForeignSniDraft == "__custom__")
                                    ? customForeignSniDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                                    : selectedForeignSniDraft
                                guard !chosen.isEmpty else { return }
                                vps.setSelfSniModeOnVPS(enabled: false, domainOrForeign: chosen, configStore: store, appState: model) { _, msg in
                                    model.showToast(msg)
                                    selfSniDraft = store.config.selfSniEnabled
                                }
                            }
                            .buttonStyle(.bordered)
                            .disabled(busySsh || vps.isProvisioningVPS || (selectedForeignSniDraft == "__custom__" && customForeignSniDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
                            .help(model.tr("Применить выбранный чужой SNI на VPS", "Apply selected foreign SNI on VPS"))
                        }
                    }

                    if selectedForeignSniDraft == "__custom__" {
                        CardRow {
                            Text(model.tr("Другой SNI (TLS 1.3 + H2)", "Custom SNI (TLS 1.3 + H2)"))
                        } trailing: {
                            TextField("", text: $customForeignSniDraft, prompt: Text("www.microsoft.com"))
                                .textFieldStyle(.plain)
                                .labelsHidden()
                                .multilineTextAlignment(.trailing)
                                .frame(minWidth: 180, maxWidth: 260)
                        }
                    }
                }

                // Optional Fallback SNI Listener (`8444/tcp`, OFF by default)
                CardRow {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(model.tr("Резервный SNI при сбое домена", "Fallback SNI if Domain Fails"))
                                .font(.body)
                            PeelInfoButton(
                                title: model.tr("Резервный порт SNI (по умолчанию выкл)", "Fallback SNI Listener (OFF by Default)"),
                                message: model.tr(
                                    "Поднимает второй порт Vision Reality (8444/tcp) на VPS с выбранным чужим SNI (по умолчанию \(store.config.effectiveFallbackSni)). Если основной домен временно перестанет отвечать или слетит сертификат, трафик сам перейдёт на резервный SNI без потери туннеля.\n\nФоновые проверки SSH также автоматически перезапускают Caddy и Hysteria2 на сервере при сбое.",
                                    "Opens a secondary Reality Vision inbound (8444/tcp) on your VPS using the chosen foreign SNI. If your primary domain stops responding or its TLS cert fails, clients fail over automatically without dropping the tunnel.\n\nBackground SSH checks also auto-restart Caddy & Hysteria2 if they stop."
                                )
                            )
                        }
                        Text(store.config.sniFallbackEnabled
                            ? model.tr("Включён: порт \(store.config.fallbackVisionPort)/tcp → \(store.config.effectiveFallbackSni) с автопереходом и самолечением.", "Enabled: \(store.config.fallbackVisionPort)/tcp → \(store.config.effectiveFallbackSni) with auto-failover.")
                            : model.tr("По умолчанию выключен. При включении создаёт запасной канал на \(store.config.effectiveFallbackSni) (\(store.config.fallbackVisionPort)/tcp).", "Off by default. Enables a backup Reality port on \(store.config.effectiveFallbackSni) (\(store.config.fallbackVisionPort)/tcp).")
                        )
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                } trailing: {
                    HStack(spacing: 8) {
                        Picker("", selection: $selectedFallbackSniDraft) {
                            ForEach(fallbackSniOptions, id: \.self) { dom in
                                Text(dom).tag(dom)
                            }
                        }
                        .labelsHidden()
                        .fixedSize()
                        .disabled(busySsh || vps.isProvisioningVPS)
                        .onChange(of: selectedFallbackSniDraft) { _, newDom in
                            guard sniDraftsHydrated else { return }
                            guard newDom != store.config.effectiveFallbackSni else { return }
                            if store.config.sniFallbackEnabled {
                                vps.setSniFallbackOnVPS(
                                    enabled: true,
                                    fallbackDomain: newDom,
                                    fallbackPort: Int(store.config.fallbackVisionPort) ?? 8444,
                                    configStore: store,
                                    appState: model
                                ) { _, msg in
                                    model.showToast(msg)
                                }
                            } else {
                                store.config.sniFallbackDomain = newDom
                                store.save()
                            }
                        }

                        NativeTahoeSwitch(
                            isOn: Binding(
                                get: { store.config.sniFallbackEnabled },
                                set: { next in
                                    vps.setSniFallbackOnVPS(
                                        enabled: next,
                                        fallbackDomain: selectedFallbackSniDraft,
                                        fallbackPort: Int(store.config.fallbackVisionPort) ?? 8444,
                                        configStore: store,
                                        appState: model
                                    ) { _, msg in
                                        model.showToast(msg)
                                    }
                                }
                            ),
                            disabled: busySsh || vps.isProvisioningVPS
                        )
                    }
                }
            } header: {
                SectionHeaderText(model.tr("Маскировка SNI · Self-SNI и резерв", "SNI Masquerading · Self-SNI & Fallback"))
            }
            .onAppear {
                sniDraftsHydrated = false
                selfSniDraft = store.config.selfSniEnabled
                let curForeign = store.config.foreignSniDomain.trimmingCharacters(in: .whitespacesAndNewlines)
                if VPSMonitor.curatedForeignSniDomains.contains(curForeign) {
                    selectedForeignSniDraft = curForeign
                } else if !curForeign.isEmpty {
                    selectedForeignSniDraft = "__custom__"
                    customForeignSniDraft = curForeign
                }
                let curFb = store.config.effectiveFallbackSni.trimmingCharacters(in: .whitespacesAndNewlines)
                selectedFallbackSniDraft = curFb.isEmpty ? "dl.google.com" : curFb
                DispatchQueue.main.async {
                    sniDraftsHydrated = true
                }
            }
            .onChange(of: store.config.selfSniEnabled) { _, newVal in
                selfSniDraft = newVal
            }
            .onChange(of: store.config.effectiveFallbackSni) { _, newFb in
                let trimmed = newFb.trimmingCharacters(in: .whitespacesAndNewlines)
                let nextVal = trimmed.isEmpty ? "dl.google.com" : trimmed
                if selectedFallbackSniDraft != nextVal {
                    sniDraftsHydrated = false
                    selectedFallbackSniDraft = nextVal
                    DispatchQueue.main.async {
                        sniDraftsHydrated = true
                    }
                }
            }

            Section {
                CardRow {
                    StatusRowLabel(
                        title: model.tr("Очистить профили других Mac на VPS", "Clean Other Macs' Profiles on VPS"),
                        subtitle: model.tr(
                            "Убирает с сервера клиентские профили и HTTPS-ссылки /sub-*/ (для телефонов, ТВ, роутеров и других устройств), загруженные с других компьютеров Mac. Профили этого Mac и сам сервер остаются нетронутыми.",
                            "Removes synced client profiles and /sub-*/ HTTPS links (for phones, TVs, routers, and other devices) uploaded from other Macs. This Mac's profiles and the VPS itself remain untouched."
                        )
                    )
                } trailing: {
                    Button(model.tr("Очистить", "Clean")) {
                        vps.cleanOtherMacsProfilesOnVPS(configStore: store, appState: model)
                    }
                    .buttonStyle(.bordered)
                    .fixedSize()
                    .disabled(busySsh || vps.isProvisioningVPS)
                }

                CardRow {
                    StatusRowLabel(
                        title: model.tr("Перевыпустить ключи доступа VPS", "Rotate VPS Access Keys"),
                        subtitle: model.tr(
                            "Генерирует новые VLESS UUID, Reality Short ID, пароль Hysteria2 и ссылки профилей /sub-<token>/ на сервере и сразу обновляет этот Mac. Любые ранее выданные конфиги и QR-коды сразу перестанут работать.",
                            "Rotates VLESS UUID, Reality Short ID, Hysteria2 password, and all profile /sub-<token>/ links on the server and updates this Mac immediately. Any previously shared configs or QR links stop working."
                        )
                    )
                } trailing: {
                    Button(model.tr("Перевыпустить", "Rotate Keys")) {
                        vps.rotateVpsAccessKeys(configStore: store, appState: model)
                    }
                    .buttonStyle(.bordered)
                    .fixedSize()
                    .disabled(busySsh || vps.isProvisioningVPS)
                }
            } header: {
                SectionHeaderText(model.tr("Управление доступом и профилями на VPS", "VPS Access & Synced Profiles"))
            }

            Section {
                readOnlyCopyRow("VPS IP", value: store.config.serverIp)
                readOnlyCopyRow(model.tr("Страна", "Country"), value: "\(model.vpsCountryName) · \(model.vpsCountryCode)")
                readOnlyCopyRow(
                    store.config.selfSniEnabled ? "Self-SNI" : model.tr("Чужой SNI", "Foreign SNI"),
                    value: store.config.effectiveServerName,
                    info: model.tr(
                        "SNI-домен для TLS 1.3 маскировки туннеля.",
                        "SNI domain used for TLS 1.3 tunnel masquerading."
                    )
                )
                readOnlyCopyRow(
                    model.tr("Вход Vision · mihomo и sing-box", "Vision Inbound · mihomo & sing-box"),
                    value: "\(store.config.visionPort)/tcp · xtls-rprx-vision",
                    info: model.tr(
                        "Основной транспорт по умолчанию для mihomo и sing-box на Mac, телефонах и ТВ. Передаёт TLS 1.3-трафик без двойного шифрования, чтобы провайдер видел обычный просмотр HTTPS-сайта.",
                        "Primary default inbound for both mihomo and sing-box on Mac, phones, and TVs. Splices TLS 1.3 streams without double encryption so ISPs see ordinary HTTPS web traffic."
                    )
                )
                readOnlyCopyRow(
                    model.tr("Вход XHTTP · опционально для mihomo", "XHTTP Inbound · optional for mihomo"),
                    value: "\(store.config.xhttpPort)/tcp · \(store.config.xhttpPath)",
                    info: model.tr(
                        "Альтернативный транспорт для mihomo: разбивает трафик на стандартные веб-запросы HTTP/2 (выбирается при необходимости в CLI/конфиге вместо Vision 443/tcp).",
                        "Optional alternative transport for mihomo, splitting streams into standard HTTP/2 requests instead of Vision 443/tcp."
                    )
                )
                readOnlyCopyRow(
                    "UUID",
                    value: store.config.uuid,
                    info: model.tr(
                        "Личный секретный идентификатор клиента VLESS (аналог длинного криптографического логина/пароля).",
                        "Your private VLESS client identifier (acts as a cryptographic credential)."
                    )
                )
                readOnlyCopyRow(
                    "Reality Public Key",
                    value: store.config.publicKey,
                    info: model.tr(
                        "Публичный ключ протокола Reality (X25519). Позволяет клиенту незаметно доказать серверу «я свой» прямо внутри рукопожатия TLS 1.3.",
                        "X25519 public key used by Reality to authenticate your client silently inside the TLS 1.3 handshake."
                    )
                )
                readOnlyCopyRow(
                    "Reality Short ID",
                    value: store.config.shortId,
                    info: model.tr(
                        "Короткая дополнительная метка авторизации клиента в протоколе Reality.",
                        "Short client tag paired with the Reality public key during authentication."
                    )
                )
                readOnlyCopyRow(
                    "TLS Fingerprint",
                    value: store.config.fingerprint,
                    info: model.tr(
                        "Подделывает криптографический отпечаток uTLS под настоящий браузер (например, Google Chrome), чтобы соединение не отличалось от обычного браузера.",
                        "Spoofs the uTLS ClientHello fingerprint to match a real browser such as Chrome."
                    )
                )
                readOnlyCopyRow(
                    model.tr("Пароль Hysteria2 · 443/udp", "Hysteria2 Password · 443/udp"),
                    value: store.config.hy2Password,
                    info: model.tr(
                        "Ключ к запасному скоростному каналу поверх UDP / QUIC. Выручает на слабом LTE, плохом Wi‑Fi в отеле или при резке TCP.",
                        "Credential for the high-speed UDP/QUIC backup channel — ideal on lossy LTE, hotel Wi‑Fi, or TCP throttling."
                    )
                )
                readOnlyCopyRow(
                    model.tr("Панель 3x-ui · локально по SSH", "3x-ui Panel · SSH Loopback"),
                    value: "127.0.0.1:\(store.config.panelPort)/\(store.config.panel3xuiPath)",
                    info: model.tr(
                        "Веб-панель серверного ядра Xray. Снаружи порт полностью закрыт файрволом: кнопка вверху справа открывает панель безопасно через временный SSH-туннель.",
                        "Web management UI for Xray on your VPS. Closed to the public internet and opened safely via an ephemeral local SSH tunnel."
                    )
                )
                if !store.config.panel3xuiUsername.isEmpty {
                    readOnlyCopyRow(model.tr("Логин 3x-ui", "3x-ui Username"), value: store.config.panel3xuiUsername)
                }
                if !store.config.panel3xuiPassword.isEmpty {
                    readOnlyCopyRow(model.tr("Пароль 3x-ui", "3x-ui Password"), value: store.config.panel3xuiPassword)
                }
            } header: {
                SectionHeaderText(model.tr("Параметры и ключи сервера (SecretsVault)", "Server Parameters & Keys (SecretsVault)"))
            } footer: {
                SectionFooterText(model.tr(
                    "Только чтение — нажми на любое значение, чтобы скопировать. На 443/tcp по умолчанию работает VLESS Reality Vision (mihomo и sing-box), на 8443/tcp — опциональный XHTTP для mihomo, на 443/udp — резервный Hysteria2.",
                    "Read-only — click any value to copy. Port 443/tcp serves default VLESS Reality Vision (mihomo & sing-box), 8443/tcp serves optional XHTTP for mihomo, and 443/udp serves Hysteria2 backup."
                ))
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .onAppear {
            sshTargetDraft = store.config.sshTarget
            sshKeyDraft = store.config.sshKeyPath
            if !SecretsVault.isCliTestMode && SecretsVault.sandboxRootUrl == nil {
                vps.refreshServerHealthIfStale(configStore: store, appState: model)
            }
        }
    }

    private func readOnlyCopyRow(_ label: String, value: String, info: String? = nil) -> some View {
        CardRow {
            HStack(spacing: 5) {
                Text(label)
                    .foregroundStyle(.primary)
                if let infoText = info {
                    PeelInfoButton(title: label, message: infoText)
                }
            }
        } trailing: {
            CopyableValue(value: value, lang: model.lang, alignment: .trailing)
        }
    }
}

// MARK: - 6. Diagnostics Matrix
struct InAppDiagnosticsView: View {
    @ObservedObject var model: AppState
    @ObservedObject var store: ConfigStore
    @ObservedObject var runner: InAppTaskRunner
    @ObservedObject var holder: MainNavHolder

    private static let eventTimeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        return df
    }()

    @ViewBuilder
    private var recentEventsSection: some View {
        if !model.recentEvents.isEmpty {
            Section {
                ForEach(Array(model.recentEvents.prefix(8))) { entry in
                    HStack(alignment: .center, spacing: 10) {
                        Image(systemName: entry.importance == .critical ? "exclamationmark.triangle.fill" : "info.circle.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(entry.importance == .critical ? StatusPalette.amber : Color.secondary)
                        Text(entry.message)
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        Text(Self.eventTimeFormatter.string(from: entry.timestamp))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                }
            } header: {
                HStack {
                    SectionHeaderText(model.tr("Недавние события", "Recent Events"))
                    Spacer()
                    Button(model.tr("Очистить", "Clear")) {
                        model.clearRecentEvents()
                    }
                    .buttonStyle(.plain)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func diagTabLabel(_ tab: DiagFilterTab) -> String {
        let title = tab.title(model.lang)
        let count: Int
        switch tab {
        case .all: count = runner.diagItems.count
        case .ok: count = runner.diagItems.filter { $0.status == "ok" }.count
        case .issues: count = runner.diagItems.filter { $0.status == "warn" || $0.status == "err" }.count
        }
        switch tab {
        case .all: return "\(title) · \(count)"
        case .ok, .issues: return count > 0 ? "\(title) · \(count)" : title
        }
    }

    private func formattedDiagDetail(_ s: String) -> String {
        guard let first = s.first else { return s }
        let upper = String(first).uppercased()
        if upper == String(first) { return s }
        return upper + s.dropFirst()
    }

    private func filteredItems(for tab: DiagFilterTab) -> [DiagCheckItem] {
        switch tab {
        case .all:
            return runner.diagItems
        case .ok:
            return runner.diagItems.filter { $0.status == "ok" }
        case .issues:
            return runner.diagItems.filter { $0.status == "warn" || $0.status == "err" }
        }
    }

    private func groupedSections(for tab: DiagFilterTab) -> [(id: String, title: String, items: [DiagCheckItem])] {
        var order: [String] = []
        var titles: [String: String] = [:]
        var map: [String: [DiagCheckItem]] = [:]
        for item in filteredItems(for: tab) {
            if map[item.group] == nil {
                order.append(item.group)
                titles[item.group] = item.groupTitle.isEmpty ? item.group : item.groupTitle
                map[item.group] = []
            }
            map[item.group]?.append(item)
        }
        return order.map { ($0, titles[$0] ?? $0, map[$0] ?? []) }
    }

    var body: some View {
        if runner.diagItems.isEmpty {
            Group {
                if runner.diagRunning {
                    VStack(spacing: 16) {
                        Spacer(minLength: 48)
                        ZStack {
                            Circle()
                                .fill(.quaternary)
                                .frame(width: 56, height: 56)
                            SmallSpinnerView(size: 24, controlSize: .regular)
                        }
                        VStack(spacing: 6) {
                            Text(model.tr("Идёт диагностика…", "Running Diagnostics…"))
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.center)
                            Text(model.tr(
                                "Проверяю Kill Switch, TUN, маршруты, утечки DNS/IPv6 и браузеры.",
                                "Probing Kill Switch, TUN, routes, DNS/IPv6 leaks & browsers."
                            ))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 420)
                        }
                        Spacer(minLength: 48)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if !model.recentEvents.isEmpty {
                    Form {
                        Section {
                            VStack(spacing: 12) {
                                ZStack {
                                    Circle()
                                        .fill(.quaternary)
                                        .frame(width: 48, height: 48)
                                    Image(systemName: "stethoscope")
                                        .font(.system(size: 20, weight: .medium))
                                        .foregroundStyle(.secondary)
                                }
                                VStack(spacing: 4) {
                                    Text(model.tr("Диагностика всех сценариев", "Full Scenario Diagnostics"))
                                        .font(.headline)
                                        .foregroundStyle(.primary)
                                        .multilineTextAlignment(.center)
                                    Text(model.tr(
                                        "Проверяет Kill Switch, TUN, маршруты, резервирование, утечки DNS/IPv6 и браузеры.",
                                        "Probes Kill Switch, TUN, routes, failover, DNS/IPv6 leaks & browsers."
                                    ))
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.center)
                                    .frame(maxWidth: 420)
                                }
                                Button(action: { runner.runDiagnostics(lang: model.lang) }) {
                                    Text(model.tr("Запустить проверку", "Run Check"))
                                        .padding(.horizontal, 8)
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.regular)
                                .disabled(model.isEngineLocked)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                        }
                        recentEventsSection
                    }
                    .formStyle(.grouped)
                    .scrollContentBackground(.hidden)
                } else {
                    CenteredEmptyState(
                        systemImage: "stethoscope",
                        title: model.tr("Диагностика всех сценариев", "Full Scenario Diagnostics"),
                        subtitle: model.tr(
                            "Проверяет Kill Switch, TUN, маршруты, резервирование, утечки DNS/IPv6 и браузеры.",
                            "Probes Kill Switch, TUN, routes, failover, DNS/IPv6 leaks & browsers."
                        )
                    ) {
                        Button(action: { runner.runDiagnostics(lang: model.lang) }) {
                            Text(model.tr("Запустить проверку", "Run Check"))
                                .padding(.horizontal, 8)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .disabled(model.isEngineLocked)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(.easeInOut(duration: 0.18), value: runner.diagRunning)
        } else {
            TabView(selection: $holder.selectedDiagTab) {
                ForEach(DiagFilterTab.allCases, id: \.self) { tab in
                    Tab(diagTabLabel(tab), systemImage: tab.icon, value: tab) {
                        diagTabContent(for: tab)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(.easeOut(duration: 0.14), value: holder.selectedDiagTab)
        }
    }

    @ViewBuilder
    private func diagTabContent(for tab: DiagFilterTab) -> some View {
        let sections = groupedSections(for: tab)
        if sections.isEmpty {
            if tab == .issues && !model.recentEvents.isEmpty {
                Form {
                    Section {
                        CardRow {
                            StatusRowLabel(
                                title: model.tr("Проблем сейчас нет", "No Active Issues Now"),
                                subtitle: model.tr(
                                    "Все проверки пройдены чисто. Ниже — недавние события, если сбой успел восстановиться сам.",
                                    "All checks passed cleanly. Recent events remain below if a transient drop recovered automatically."
                                ),
                                statusIcon: "checkmark.circle.fill",
                                statusIconColor: StatusPalette.green
                            )
                        }
                    }
                    recentEventsSection
                }
                .formStyle(.grouped)
                .scrollContentBackground(.hidden)
            } else {
                CenteredEmptyState(
                    systemImage: tab == .issues ? "checkmark.circle" : "stethoscope",
                    title: tab == .issues
                        ? model.tr("Проблем не обнаружено", "No Issues Found")
                        : model.tr("Нет записей", "No Items"),
                    subtitle: tab == .issues
                        ? model.tr("Все сценарии работают чисто.", "All scenarios passed cleanly.")
                        : ""
                ) {
                    EmptyView()
                }
            }
        } else {
            Form {
                if tab == .all {
                    recentEventsSection
                }
                ForEach(sections, id: \.id) { sec in
                    Section {
                        ForEach(sec.items) { item in
                            VStack(alignment: .leading, spacing: 10) {
                                HStack(alignment: .center, spacing: 12) {
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(item.title)
                                            .font(.body)
                                            .foregroundStyle(.primary)
                                        if !item.detail.isEmpty {
                                            Text(formattedDiagDetail(item.detail))
                                                .font(.subheadline)
                                                .foregroundStyle(.secondary)
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                        if !item.hint.isEmpty {
                                            let tipPrefix = Text(model.tr("Совет: ", "Tip: ")).fontWeight(.medium)
                                            Text("\(tipPrefix)\(item.hint)")
                                                .font(.subheadline)
                                                .foregroundStyle(.secondary)
                                                .fixedSize(horizontal: false, vertical: true)
                                                .padding(.top, 2)
                                        }
                                    }
                                    Spacer(minLength: 10)
                                    Image(systemName: statusIcon(for: item.status))
                                        .font(.system(size: 16))
                                        .foregroundStyle(colorFor(item.status))
                                }

                                let actionsToShow: [DiagFixAction] = {
                                    if !item.fixActions.isEmpty { return item.fixActions }
                                    if !item.action.isEmpty {
                                        return [DiagFixAction(id: item.action, label: defaultFixLabel(item.action))]
                                    }
                                    return []
                                }()
                                if !actionsToShow.isEmpty && (item.status == "warn" || item.status == "err") {
                                    Divider().opacity(0.45)
                                    HStack(spacing: 8) {
                                        let cardFixing = runner.fixingCheckIds.contains(item.checkId)
                                        let cardDisabled = runner.isFixingAll || runner.fixingDiagActionId != nil || cardFixing || model.isEngineLocked
                                        ForEach(Array(actionsToShow.enumerated()), id: \.element.id) { idx, act in
                                            let isBusy = (runner.fixingDiagActionId == act.id) || (idx == 0 && cardFixing)
                                            let fixBtn = Button {
                                                runner.applyDiagFix(
                                                    actionId: act.id,
                                                    itemCheckId: item.checkId,
                                                    model: model,
                                                    store: store,
                                                    holder: holder
                                                )
                                            } label: {
                                                HStack(spacing: 5) {
                                                    if isBusy { SmallSpinnerView(size: 11, controlSize: .small) }
                                                    Text(act.label)
                                                }
                                            }
                                            if idx == 0 {
                                                fixBtn
                                                    .buttonStyle(.borderedProminent)
                                                    .controlSize(.small)
                                                    .disabled(cardDisabled)
                                                    .help(model.tr("Выполнить рекомендуемое исправление", "Run recommended fix"))
                                            } else {
                                                fixBtn
                                                    .buttonStyle(.bordered)
                                                    .controlSize(.small)
                                                    .disabled(cardDisabled)
                                                    .help(model.tr("Выполнить действие: \(act.label)", "Run action: \(act.label)"))
                                            }
                                        }
                                        Spacer(minLength: 0)
                                    }
                                }
                            }
                            .padding(.horizontal, 4)
                            .padding(.vertical, 4)
                        }
                    } header: {
                        SectionHeaderText(sec.title)
                    }
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
        }
    }

    private func defaultFixLabel(_ action: String) -> String {
        switch action {
        case "fix_core": return model.tr("Починить ядро", "Repair Core")
        case "fix_routes": return model.tr("Починить маршруты", "Fix Routes")
        case "fix_cli_mcp": return model.tr("Установить CLI и PATH", "Install CLI & PATH")
        case "install_ks", "install_daemons": return model.tr("Переустановить службы", "Install Daemons")
        case "rules_sync": return model.tr("Обновить базы правил", "Sync Rule Lists")
        case "vps": return model.tr("Открыть VPS", "Open VPS")
        case "browsers": return model.tr("Открыть браузеры", "Open Browsers")
        case "settings": return model.tr("Открыть настройки", "Open Settings")
        default: return model.tr("Исправить", "Fix")
        }
    }

    private func statusIcon(for status: String) -> String {
        switch status {
        case "ok": return "checkmark.circle.fill"
        case "warn": return "exclamationmark.triangle.fill"
        case "err": return "xmark.circle.fill"
        case "standby": return "pause.circle.fill"
        default: return "info.circle.fill"
        }
    }

    private func colorFor(_ status: String) -> Color {
        switch status {
        case "ok": return StatusPalette.green
        case "warn": return StatusPalette.amber
        case "err": return StatusPalette.red
        case "standby": return StatusPalette.amber
        default: return .secondary
        }
    }
}

// MARK: - 7. Unified Browsers (Dedicated Per-Browser Cards, Extensions & Live Privacy Test)
struct BrowsersUnifiedView: View {
    @ObservedObject var model: AppState
    @ObservedObject var server: BrowserTestServer
    @State private var selectedBrowserId: String = "DEFAULT"

    var body: some View {
        Form {
            Section {
                CardRow {
                    StatusRowLabel(
                        title: model.tr("Строгая блокировка WebRTC UDP", "Strict WebRTC UDP Block"),
                        subtitle: model.tr(
                            "Вкл — полный запрет прямого UDP во всех управляемых браузерах. Выкл — локальный IP остаётся скрыт, но работают звонки в Google Meet и Discord.",
                            "On — blocks non-proxied UDP completely across managed browsers. Off — LAN IP stays hidden while Google Meet and Discord calls work."
                        )
                    )
                } trailing: {
                    NativeTahoeSwitch(
                        isOn: Binding(
                            get: { model.effectiveWebrtc },
                            set: { model.toggleWebrtcProtection(enable: $0) }
                        ),
                        disabled: model.isBusy("webrtc_prot") || model.detectedBrowsers.isEmpty
                    )
                }
            } header: {
                SectionHeaderText(model.tr("Режим веб-звонков · WebRTC", "Web Calls · WebRTC Mode"))
            } footer: {
                SectionFooterText(model.tr("После изменения политик или расширений полностью перезапусти браузеры через Cmd+Q.", "Quit & reopen browsers with Cmd+Q after applying policies or extensions."))
            }

            if model.detectedBrowsers.isEmpty {
                Section {
                    CardRow {
                        Text(model.tr("Сторонние Chromium/Gecko браузеры не найдены (Safari изолирован в App Sandbox и защищается системным туннелем).", "No Chromium/Gecko browsers detected."))
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    SectionHeaderText(model.tr("Браузеры", "Browsers"))
                }
            } else {
                ForEach(model.detectedBrowsers) { br in
                    if br.engine == .safari {
                        Section {
                            CardRow {
                                VStack(alignment: .leading, spacing: 5) {
                                    HStack(alignment: .center, spacing: 6) {
                                        Text(model.tr("Системная защита macOS · WebKit", "macOS System Protection · WebKit"))
                                            .font(.body)
                                            .foregroundStyle(.primary)
                                        PeelInfoButton(
                                            title: "Safari · macOS",
                                            message: model.tr(
                                                "Почему нет переключателя политик и расширений: Apple изолирует расширения Safari и статус «Частного узла» внутри системной песочницы macOS (App Sandbox), поэтому блокировщик контента включается вручную в Safari → Настройки → Расширения.\n\nЗачем выключать «Частный узел» (iCloud Private Relay): если он включён в подписке iCloud+, Safari заворачивает запросы в прокси Apple в обход твоих региональных категорий маршрутов.",
                                                "Why there are no automatic policy toggles: Apple isolates Safari extensions and Private Relay state inside the macOS App Sandbox, so extensions are managed in Safari → Settings → Extensions.\n\nWhy disable iCloud Private Relay: when active, Safari routes requests through Apple relays instead of your regional routing categories."
                                            )
                                        )
                                    }
                                    HStack(alignment: .center, spacing: 5) {
                                        Image(systemName: model.clashConnected ? "checkmark.circle.fill" : "pause.circle.fill")
                                            .font(.system(size: 12, weight: .semibold))
                                            .foregroundStyle(model.clashConnected ? StatusPalette.green : StatusPalette.amber)
                                            .accessibilityHidden(true)
                                        Text(
                                            model.clashConnected
                                                ? model.tr("Защищён · системный туннель, Kill Switch и Apple mDNS активны", "Protected · system tunnel, Kill Switch & Apple mDNS active")
                                                : model.tr("В ожидании · защита включается автоматически вместе с системным туннелем", "Standby · protection activates automatically with the system tunnel")
                                        )
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                    }
                                    Text(model.tr(
                                        "Держи выключенным «Частный узел» (iCloud Private Relay) в системных настройках iCloud, чтобы Safari соблюдал твои региональные правила маршрутов.",
                                        "Keep iCloud Private Relay turned off in macOS Settings so Safari obeys your regional category rules."
                                    ))
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        } header: {
                            browserSectionHeader(title: "Safari · WebKit", isDefault: br.isDefault)
                        }
                    } else {
                        Section {
                            CardRow {
                                StatusRowLabel(
                                    title: model.tr("Политики приватности", "Privacy Policies"),
                                    subtitle: model.effectiveBrowserConfigured(br)
                                        ? model.tr("Активны · сторонний DoH выключен, геолокация закрыта, защита WebRTC включена", "Active · DoH off, geolocation blocked, WebRTC protected")
                                        : model.tr("Не применены · браузер может обходить системный DNS и запрашивать геолокацию", "Not applied · browser may use custom DoH and geolocation")
                                )
                            } trailing: {
                                NativeTahoeSwitch(
                                    isOn: Binding(
                                        get: { model.effectiveBrowserConfigured(br) },
                                        set: { model.toggleBrowser(br, enable: $0) }
                                    ),
                                    disabled: model.isBusy("br_\(br.id)")
                                )
                            }

                            ForEach(extensionsForBrowser(br), id: \.key) { item in
                                browserExtensionRow(br: br, item: item)
                            }
                        } header: {
                            browserSectionHeader(title: "\(br.name) · \(br.engine.rawValue)", isDefault: br.isDefault)
                        }
                    }
                }
            }

            Section {
                CardRow {
                    Text(model.tr("Браузер", "Browser"))
                        .foregroundStyle(.primary)
                } trailing: {
                    HStack(alignment: .center, spacing: 10) {
                        Picker(selection: $selectedBrowserId) {
                            Text("\(model.tr("По умолчанию", "Default")) · \(model.defaultSystemBrowserName)").tag("DEFAULT")
                            ForEach(model.detectedBrowsers) { br in
                                Text("\(br.name) · \(br.engine.rawValue)").tag(br.id)
                            }
                        } label: {
                            EmptyView()
                        }
                        .labelsHidden()
                        .fixedSize()

                        Button(action: {
                            let picked = model.detectedBrowsers.first { $0.id == selectedBrowserId }
                            let worldRouteRaw = model.categoryGroups.first(where: { $0.name == "🌍 Мир" })?.now ?? model.configStore.config.activeProfile.defaults.world
                            let worldRoute = ConfigStore.normalizeLegacyRoute(worldRouteRaw)
                            let worldUsesVps = model.configStore.config.effectiveRoutingMode(for: model.configStore.config.activeProfile.routingMode, profileId: model.configStore.config.activeProfileId).usesVps
                                && (worldRoute == "VPS" || worldRoute == "VPS (Hysteria2)" || worldRoute.contains("→ VPS"))
                                && !model.configStore.config.serverIp.isEmpty
                            let expIp = worldUsesVps ? model.configStore.config.serverIp : model.externalIp
                            server.startAndOpen(
                                browser: picked,
                                defaultBrowserName: model.defaultSystemBrowserName,
                                expectedIp: expIp,
                                lang: model.lang
                            )
                        }) {
                            HStack(spacing: 5) {
                                if server.isRunning { SmallSpinnerView() }
                                Text(model.tr("Запустить тест", "Run Test"))
                            }
                        }
                        .buttonStyle(.bordered)
                        .fixedSize()
                        .disabled(server.isRunning)
                    }
                }

                if server.isRunning || (server.lastReport == nil && !server.statusMessage.isEmpty) {
                    CardRow {
                        Text(server.statusMessage)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                SectionHeaderText(model.tr("Живой тест приватности · 127.0.0.1", "Live Privacy Test · 127.0.0.1"))
            }

            if let rep = server.lastReport {
                Section {
                    testResultRow("IPv4",
                                  rep.ipv4.isEmpty ? "—" : rep.ipv4,
                                  icon: rep.ipv4.isEmpty ? "xmark.circle.fill" : "checkmark.circle.fill",
                                  color: rep.ipv4.isEmpty ? StatusPalette.red : StatusPalette.green)
                    testResultRow("IPv6",
                                  rep.ipv6Blocked ? model.tr("Заблокирован (утечки нет)", "Blocked (No Leak)") : "LEAK: \(rep.ipv6Address)",
                                  icon: rep.ipv6Blocked ? "checkmark.circle.fill" : "xmark.circle.fill",
                                  color: rep.ipv6Blocked ? StatusPalette.green : StatusPalette.red)
                    testResultRow("WebRTC ICE",
                                  rep.webrtcLeaked ? ("LEAK: " + rep.webrtcIps.joined(separator: ", ")) : model.tr("Утечки нет", "No Leak"),
                                  icon: rep.webrtcLeaked ? "xmark.circle.fill" : "checkmark.circle.fill",
                                  color: rep.webrtcLeaked ? StatusPalette.red : StatusPalette.green)
                    testResultRow("TimeZone",
                                  rep.timezone.isEmpty ? "—" : rep.timezone,
                                  icon: rep.timezone.isEmpty ? "exclamationmark.triangle.fill" : "checkmark.circle.fill",
                                  color: rep.timezone.isEmpty ? StatusPalette.amber : StatusPalette.green)
                    testResultRow("Geolocation API",
                                  rep.geoBlocked ? model.tr("Заблокирована", "Blocked") : rep.geoDetail,
                                  icon: rep.geoBlocked ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
                                  color: rep.geoBlocked ? StatusPalette.green : StatusPalette.amber)
                } header: {
                    let when = formatTestDate(rep.timestamp)
                    SectionHeaderText(model.tr(
                        "Результаты теста · \(rep.browserName) · \(when)",
                        "Test Results · \(rep.browserName) · \(when)"
                    ))
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    private struct BrowserExtSpec {
        let key: String
        let name: String
        let storeUrl: String
        let instruction: String
    }

    private func extensionsForBrowser(_ br: DetectedBrowser) -> [BrowserExtSpec] {
        switch br.engine {
        case .chromium:
            var list: [BrowserExtSpec] = [
                BrowserExtSpec(
                    key: "tz",
                    name: "Spoof Timezone",
                    storeUrl: URL_EXT_TIMEZONE,
                    instruction: model.tr(
                        "1. Нажми на иконку расширения и выбери «Update Timezone from IP».\n2. Открой Options и включи автообновление.\n\nЧасовой пояс браузера автоматически подстроится под твой выходной IP (например, VPS \(model.vpsCountryCode)).",
                        "1. Click the extension icon and choose “Update Timezone from IP”.\n2. Open Options and enable automatic updates.\n\nYour browser timezone will follow your exit IP automatically (e.g., VPS \(model.vpsCountryCode))."
                    )
                ),
                BrowserExtSpec(
                    key: "rtc",
                    name: "WebRTC Leak Prevent",
                    storeUrl: URL_EXT_WEBRTC,
                    instruction: model.tr(
                        "1. Нажми на иконку расширения и открой Options.\n2. Выбери «Disable non-proxied UDP» (или «Default public interface only» для веб-звонков).\n3. Нажми «Apply settings».",
                        "1. Click the extension icon and open Options.\n2. Select “Disable non-proxied UDP” (or “Default public interface only” for web calls).\n3. Click “Apply settings”."
                    )
                )
            ]
            if !br.id.lowercased().hasPrefix("com.brave.") {
                list.append(
                    BrowserExtSpec(
                        key: "ub",
                        name: "uBlock Origin Lite",
                        storeUrl: URL_EXT_UBLOCK_LITE,
                        instruction: model.tr(
                            "1. Нажми на иконку расширения и выбери режим «Optimal» или «Complete».\n2. В настройках включи фильтры «EasyPrivacy» и «Peter Lowe».",
                            "1. Click the extension icon and set filtering mode to “Optimal” or “Complete”.\n2. In Settings, enable “EasyPrivacy” and “Peter Lowe”."
                        )
                    )
                )
            }
            return list
        case .gecko:
            return [
                BrowserExtSpec(
                    key: "ub",
                    name: "uBlock Origin",
                    storeUrl: "https://addons.mozilla.org/firefox/addon/ublock-origin/",
                    instruction: model.tr(
                        "В настройках uBlock Origin открой вкладку «Списки фильтров» и убедись, что включены «EasyPrivacy» и «Peter Lowe’s Ad and tracking server list».",
                        "In uBlock Origin settings, open Filter lists and ensure EasyPrivacy and Peter Lowe’s list are enabled."
                    )
                )
            ]
        case .safari:
            return []
        }
    }

    @ViewBuilder
    private func browserSectionHeader(title: String, isDefault: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            SectionHeaderText(title)
            if isDefault {
                Text(model.tr("По умолчанию", "Default"))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(
                        Capsule(style: .continuous)
                            .fill(Color(nsColor: .tertiarySystemFill))
                    )
            }
        }
    }

    private func browserExtensionRow(br: DetectedBrowser, item: BrowserExtSpec) -> some View {
        let state = br.extStates[item.key] ?? .missing
        let stateSubtitle: String = {
            switch state {
            case .installed:
                return model.tr("Установлено", "Installed")
            case .queued:
                return model.tr("Добавлено в политику · перезапусти браузер через Cmd+Q", "Queued in policy · restart browser with Cmd+Q")
            case .missing:
                return model.tr("Не установлено", "Not installed")
            }
        }()
        let stateIcon: String = {
            switch state {
            case .installed: return "checkmark.circle.fill"
            case .queued: return "clock.fill"
            case .missing: return "minus.circle"
            }
        }()
        let stateIconColor: Color = {
            switch state {
            case .installed: return StatusPalette.green
            case .queued: return StatusPalette.amber
            case .missing: return .secondary
            }
        }()
        let isAdded = (state == .installed || state == .queued)

        return CardRow {
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .center, spacing: 6) {
                    Text(item.name)
                        .font(.body)
                        .foregroundStyle(.primary)
                    PeelInfoButton(title: item.name, message: item.instruction)
                }
                HStack(alignment: .center, spacing: 5) {
                    Image(systemName: stateIcon)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(stateIconColor)
                        .accessibilityHidden(true)
                    Text(stateSubtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } trailing: {
            HStack(alignment: .center, spacing: 6) {
                ActionIconButton(
                    systemImage: "arrow.up.right",
                    helpText: model.tr("Открыть страницу расширения в магазине", "Open in Store")
                ) {
                    model.openUrl(item.storeUrl)
                }

                ActionIconButton(
                    systemImage: isAdded ? "trash" : "plus",
                    helpText: isAdded
                        ? model.tr("Убрать расширение из \(br.name)", "Remove from \(br.name)")
                        : model.tr("Установить расширение в \(br.name)", "Install in \(br.name)"),
                    disabled: model.isBusy("ext_\(br.id)_\(item.key)") || model.isBusy("ext_\(item.key)") || model.isBusy("ext_all")
                ) {
                    model.toggleExtensionForBrowser(br, extKey: item.key, install: !isAdded)
                }
            }
        }
    }

    private static let testDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "dd.MM.yyyy, HH:mm:ss"
        return df
    }()

    private func formatTestDate(_ date: Date) -> String {
        Self.testDateFormatter.string(from: date)
    }

    private func testResultRow(_ title: String, _ detail: String, icon: String, color: Color) -> some View {
        CardRow {
            Text(title)
                .foregroundStyle(.primary)
        } trailing: {
            HStack(alignment: .center, spacing: 8) {
                Text(detail)
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                Image(systemName: icon)
                    .font(.system(size: 15))
                    .foregroundStyle(color)
            }
        }
    }
}

// MARK: - 8. Settings (Global Appearance, Access Lock, Core/Schedule, Daemons, App/Component Updates, Backups & AI Context)
struct SettingsUnifiedView: View {
    @ObservedObject var model: AppState
    @ObservedObject var runner: InAppTaskRunner
    @ObservedObject var store: ConfigStore
    @ObservedObject var appUpdater: AppUpdater
    @ObservedObject var authLock: AuthLockManager

    @State private var showUpdateRepoConfig: Bool = false
    @State private var didAuthUpdateRepoSection: Bool = false
    @State private var updateRepoDraft: String = ""
    @State private var updateTokenDraft: String = ""
    @State private var showMcpClientsList: Bool = false
    @State private var logsRefreshTick: Int = 0

    private var hasAnyComponentUpdate: Bool {
        model.singBoxUpdateAvailable || model.mihomoUpdateAvailable || model.luluUpdateAvailable
    }

    static func loadAIPrompt(lang: AppLang) -> String {
        let code = lang == .en ? "en" : "ru"
        let filename = "ai-prompt-\(code)"
        let fm = FileManager.default
        var candidates: [URL] = []
        if let u = Bundle.main.url(forResource: filename, withExtension: "md") {
            candidates.append(u)
        }
        if let resDir = Bundle.main.resourceURL {
            candidates.append(resDir.appendingPathComponent("\(filename).md"))
        }
        if !WORK_DIR_PATH.isEmpty {
            candidates.append(URL(fileURLWithPath: WORK_DIR_PATH).appendingPathComponent("macos/Assets/\(filename).md"))
        }
        let sourceRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        candidates.append(sourceRoot.appendingPathComponent("macos/Assets/\(filename).md"))

        for url in candidates where fm.fileExists(atPath: url.path) {
            if let text = try? String(contentsOf: url, encoding: .utf8),
               !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return text
            }
        }
        return ""
    }

    private var aiAssistantPrompt: String {
        Self.loadAIPrompt(lang: model.lang)
    }

    var body: some View {
        let canUpdateEverything = appUpdater.status.hasUpdate || hasAnyComponentUpdate
        let updateSummaryParts: [String] = {
            var parts: [String] = []
            if appUpdater.status.hasUpdate {
                parts.append("shytokryto v\(appUpdater.status.latestVersion)")
            }
            if model.singBoxUpdateAvailable { parts.append("sing-box") }
            if model.mihomoUpdateAvailable { parts.append("mihomo") }
            if model.luluUpdateAvailable { parts.append("LuLu Firewall") }
            return parts
        }()
        let rulesSyncedSub: String = {
            if model.isBusy("rules_sync") {
                return model.tr("Загружаю и компилирую чистые базы geosite/geoip…", "Fetching and compiling clean geosite/geoip lists…")
            }
            if let dt = model.formatShortDate(model.rulesLastUpdatedDate) {
                return model.tr(
                    "Обновлены: \(dt) · без IP-чекеров и лишних доменов банков.",
                    "Updated: \(dt) · IP-checkers and bank false positives stripped."
                )
            }
            return model.tr(
                "Активен встроенный офлайн-базис — нажми «Обновить базы» для загрузки полных списков.",
                "Offline bootstrap lists active — click Sync Lists to download full remote sets."
            )
        }()

        Form {
            // Conditional Top Banner: One-Click Update All
            if canUpdateEverything {
                Section {
                    CardRow {
                        StatusRowLabel(
                            title: model.tr("Доступны обновления", "Updates Available"),
                            subtitle: updateSummaryParts.joined(separator: " · "),
                            statusIcon: "arrow.down.circle.fill",
                            statusIconColor: Color.accentColor
                        )
                    } trailing: {
                        Button {
                            let needDeps = hasAnyComponentUpdate
                            let needApp = appUpdater.status.hasUpdate
                            let runAppStep = {
                                guard needApp else { return }
                                guard !model.isEngineLocked else {
                                    model.showToast(model.tr("Обновление приложения отложено — дождитесь завершения текущей операции ядра", "App update deferred — wait for current core task to finish"))
                                    return
                                }
                                appUpdater.applyUpdateFromGitHub(configStore: store, appState: model, lang: model.lang) { _, msg in
                                    model.showToast(msg)
                                }
                            }
                            let runRulesAndApp = {
                                model.syncRulesNow(silent: true) { ok in
                                    guard ok else {
                                        model.showToast(model.tr("Ошибка обновления баз правил — обновление приложения отменено", "Rule-sets sync failed — app update aborted"))
                                        return
                                    }
                                    runAppStep()
                                }
                            }
                            if needDeps {
                                model.updateDependencyInApp("deps") { ok in
                                    guard ok else {
                                        model.showToast(model.tr("Ошибка обновления компонентов — прервано", "Component update failed — sequence aborted"))
                                        return
                                    }
                                    runRulesAndApp()
                                }
                            } else {
                                runRulesAndApp()
                            }
                        } label: {
                            HStack(spacing: 5) {
                                if appUpdater.isUpdating || model.isBusy("dep_update") || model.isBusy("rules_sync") { SmallSpinnerView() }
                                Text(model.tr("Обновить всё", "Update All"))
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(appUpdater.isUpdating || runner.isRunning || model.isBusy("dep_update") || model.isBusy("rules_sync") || model.isEngineLocked)
                        .fixedSize()
                    }
                }
            }

            // Section 1A: Appearance & Interface
            Section {
                CardRow {
                    StatusRowLabel(
                        title: model.tr("Тема оформления", "Appearance"),
                        subtitle: model.tr("Системная, светлая или тёмная тема интерфейса.", "Follow macOS system setting or force Light / Dark mode.")
                    )
                } trailing: {
                    Picker("", selection: Binding(
                        get: { model.appearanceMode },
                        set: { model.setAppearanceMode($0) }
                    )) {
                        ForEach(AppAppearanceMode.allCases, id: \.self) { m in
                            Text(m.title(model.lang)).tag(m)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }

                CardRow {
                    StatusRowLabel(
                        title: model.tr("Иконка приложения", "App Visibility"),
                        subtitle: model.tr("Где показывать shytokryto — в менюбаре, в Dock или в обоих местах.", "Where shytokryto is shown — Menu Bar, Dock, or both.")
                    )
                } trailing: {
                    Picker("", selection: Binding(
                        get: { model.presenceMode },
                        set: { model.setPresenceMode($0) }
                    )) {
                        ForEach(AppPresenceMode.allCases, id: \.self) { p in
                            Text(p.title(model.lang)).tag(p)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }

                if model.presenceMode != .dockOnly {
                    CardRow {
                        StatusRowLabel(
                            title: model.tr("Цвет иконки в строке меню", "Menu Bar Icon Tint"),
                            subtitle: model.tr(
                                "Можно подсвечивать только центр катушки или всю иконку — всегда по статусу либо только при предупреждениях и сбоях.",
                                "Tint either the spool center or the full icon — always reflecting live status, or monochrome unless warnings/errors occur."
                            )
                        )
                    } trailing: {
                        Picker("", selection: Binding(
                            get: { model.menubarTintMode },
                            set: { model.setMenubarTintMode($0) }
                        )) {
                            ForEach(MenubarTintMode.allCases, id: \.self) { tm in
                                Text(tm.title(model.lang)).tag(tm)
                            }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                }
                CardRow {
                    StatusRowLabel(
                        title: model.tr("Автоматическое имя нового профиля", "Auto-Name New Profiles"),
                        subtitle: model.tr(
                            "Подставляет короткое название звезды или космического объекта при создании профиля; если выключено, поле имени открывается пустым.",
                            "Prefills a short star or cosmos name when creating a profile; leave OFF to always type a name manually."
                        )
                    )
                } trailing: {
                    NativeTahoeSwitch(
                        isOn: Binding(
                            get: { store.config.autoGenerateProfileName },
                            set: {
                                store.config.autoGenerateProfileName = $0
                                store.save()
                            }
                        )
                    )
                }

                CardRow {
                    StatusRowLabel(
                        title: model.tr("Показывать QR-коды без размытия", "Always Show Unblurred QR Codes"),
                        subtitle: model.tr(
                            "По умолчанию матрица QR в «Установках» размыта (логотип клиента остаётся чётким) и открывается при наведении на карточку, а над самим QR курсор скрывается для удобного сканирования. Включи, чтобы показывать QR постоянно.",
                            "By default, QR matrices in Client Setup stay blurred (keeping the client logo sharp) until you hover anywhere on the card, and the cursor hides over the QR box for clean scanning. Turn ON to keep QR codes visible at all times."
                        )
                    )
                } trailing: {
                    NativeTahoeSwitch(
                        isOn: Binding(
                            get: { store.config.alwaysShowQrCodes },
                            set: {
                                store.config.alwaysShowQrCodes = $0
                                store.save()
                            }
                        )
                    )
                }
            } header: {
                SectionHeaderText(model.tr("Оформление и интерфейс", "Appearance & Interface"))
            }

            // Section 1B: Access Lock
            Section {
                CardRow {
                    StatusRowLabel(
                        title: model.tr("Защита ключей и правил · Touch ID / пароль", "Lock Keys & Rules · Touch ID / Password"),
                        subtitle: store.config.requireBiometricAuth
                            ? model.tr(
                                "Включена: доступ к ключам VPS, подпискам, правилам и QR требует подтверждения (отключение тоже подтверждается Touch ID).",
                                "Enabled: VPS keys, subscriptions, rules, and QR pairing require authentication (disabling also prompts Touch ID)."
                            )
                            : model.tr(
                                "Отключена: разделы с ключами, подписками и QR открываются сразу без запроса Touch ID.",
                                "Disabled: keys, subscriptions, and QR pairing sections open immediately without Touch ID."
                            )
                    )
                } trailing: {
                    NativeTahoeSwitch(
                        isOn: Binding(
                            get: { store.config.requireBiometricAuth },
                            set: { wantLock in
                                if wantLock {
                                    store.config.requireBiometricAuth = true
                                    store.save()
                                    authLock.setProtectionEnabled(true)
                                } else {
                                    authLock.verifyOwnerOnce(
                                        reason: model.tr("отключить защиту доступа Touch ID в shytokryto", "disable Touch ID access lock in shytokryto")
                                    ) { ok in
                                        if ok {
                                            store.config.requireBiometricAuth = false
                                            store.save()
                                            authLock.setProtectionEnabled(false)
                                            model.showToast(model.tr("Блокировка доступа отключена", "Access lock disabled"))
                                        }
                                    }
                                }
                            }
                        )
                    )
                }
            } header: {
                SectionHeaderText(model.tr("Защита доступа", "Access Protection"))
            }

            // Section 1C: Startup, Notifications & Quick Setup
            Section {
                CardRow {
                    StatusRowLabel(
                        title: model.tr("Запускать shytokryto при входе в macOS", "Launch shytokryto at macOS Login"),
                        subtitle: model.tr(
                            "Автоматически поднимает иконку статус-бара при входе в систему (фоновая служба туннеля стартует сама на уровне macOS).",
                            "Starts the status-bar controller automatically on login (root tunnel daemon starts at boot)."
                        )
                    )
                } trailing: {
                    NativeTahoeSwitch(
                        isOn: Binding(
                            get: { model.launchAtLoginEnabled },
                            set: { model.setLaunchAtLogin($0) }
                        )
                    )
                }

                CardRow {
                    StatusRowLabel(
                        title: model.tr("Открывать окно при запуске приложения", "Open Main Window on Launch"),
                        subtitle: model.tr(
                            "По умолчанию выключено: приложение запускается тихо в строке меню без всплывающего окна.",
                            "Off by default: launches silently in the menu bar without popping open the main window."
                        )
                    )
                } trailing: {
                    NativeTahoeSwitch(
                        isOn: Binding(
                            get: { model.openWindowOnLaunch },
                            set: { model.setOpenWindowOnLaunch($0) }
                        )
                    )
                }

                CardRow {
                    let notifDenied = model.notificationAuthStatus == .denied
                    StatusRowLabel(
                        title: model.tr("Системные уведомления macOS", "macOS System Notifications"),
                        subtitle: notifDenied
                            ? model.tr(
                                "Уведомления отклонены в macOS — разреши shytokryto в Системных настройках.",
                                "Notifications are denied in macOS — allow shytokryto in System Settings."
                            )
                            : model.tr(
                                "По умолчанию выключены. При режиме «Только важные» присылает баннеры только о сбоях, авторезерве, Kill Switch, гостевом Wi‑Fi и обновлениях.",
                                "Off by default. Important Only sends macOS banners exclusively for errors, failover, Kill Switch, Captive Wi‑Fi, and updates."
                            ),
                        statusIcon: notifDenied ? "exclamationmark.triangle.fill" : nil,
                        statusIconColor: notifDenied ? StatusPalette.amber : nil
                    )
                } trailing: {
                    HStack(spacing: 8) {
                        if model.notificationAuthStatus == .denied {
                            Button(model.tr("Настройки…", "Settings…")) {
                                model.openNotificationSystemSettings()
                            }
                            .buttonStyle(.bordered)
                            .fixedSize()
                        }
                        Picker("", selection: Binding(
                            get: { model.desktopNotificationLevel },
                            set: { model.setDesktopNotificationLevel($0) }
                        )) {
                            ForEach(DesktopNotificationLevel.allCases, id: \.self) { lvl in
                                Text(lvl.title(model.lang)).tag(lvl)
                            }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                }

                CardRow {
                    StatusRowLabel(
                        title: model.tr("Всплывающие уведомления в окне", "In-App Toast Notifications"),
                        subtitle: model.tr(
                            "Нижняя плашка отклика в окне приложения (карточки критических проблем в «Маршрутах» и «VPS» видны всегда).",
                            "Bottom status toast inside the app window (critical issue banners in Routes and VPS remain visible)."
                        )
                    )
                } trailing: {
                    Picker("", selection: Binding(
                        get: { model.inAppToastLevel },
                        set: { model.setInAppToastLevel($0) }
                    )) {
                        ForEach(InAppToastLevel.allCases, id: \.self) { lvl in
                            Text(lvl.title(model.lang)).tag(lvl)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }

                CardRow {
                    StatusRowLabel(
                        title: model.tr("Экран приветствия и быстрой настройки", "Welcome & Quick Setup Wizard"),
                        subtitle: model.tr(
                            "Мастер первичного подключения подписки VPN, проверки сервера по SSH и домена Self-SNI.",
                            "Interactive setup assistant for VPN subscription, SSH server check, and Self-SNI domain."
                        )
                    )
                } trailing: {
                    Button(model.tr("Открыть", "Open")) {
                        model.reopenOnboarding()
                    }
                    .fixedSize()
                    .help(model.tr("Открыть экран быстрой настройки заново", "Reopen the quick setup onboarding overlay"))
                }
            } header: {
                SectionHeaderText(model.tr("Запуск, уведомления и быстрая настройка", "Startup, Notifications & Quick Setup"))
            }

            // Section 2: Routing Core, Captive Wi-Fi & Sync Schedule
            Section {
                CardRow {
                    StatusRowLabel(
                        title: model.tr("Движок туннеля · Ядро", "Tunnel Engine · Core"),
                        subtitle: model.tr(
                            "Основное фоновое ядро mihomo (0 окон, 25с авто-фоллбек) с переключателем в 1 клик на sing-box.",
                            "Headless mihomo primary engine (0 popup windows, 25s auto-fallback) with one-click switch to sing-box."
                        )
                    )
                } trailing: {
                    Picker(selection: Binding(
                        get: { store.config.coreEngine },
                        set: { model.switchCoreEngine($0) }
                    )) {
                        ForEach(CoreEngine.allCases, id: \.self) { eng in
                            Text(eng.title(model.lang)).tag(eng)
                        }
                    } label: {
                        EmptyView()
                    }
                    .labelsHidden()
                    .fixedSize()
                    .disabled(model.isEngineLocked)
                }

                CardRow {
                    TimelineView(.periodic(from: .now, by: model.isCaptivePortalActive ? 1.0 : 60.0)) { _ in
                        let remSecs = model.captivePortalRemainingSeconds
                        StatusRowLabel(
                            title: model.tr("Вход в гостевой Wi‑Fi · отель / аэропорт", "Captive Wi‑Fi Login · Hotel / Airport"),
                            subtitle: model.isCaptivePortalActive
                                ? model.tr("Защита на паузе ещё \(remSecs) с для входа на страницу авторизации сети — после входа или таймера туннель и Kill Switch включатся сами.", "Protection paused for \(remSecs)s to pass network login — tunnel and Kill Switch resume automatically right after.")
                                : model.tr("Ставит туннель и Kill Switch на паузу на 5 минут для авторизации в сети отеля или аэропорта и сам возвращает защиту обратно.", "Pauses tunnel & Kill Switch for 5 minutes to pass hotel/airport login, then restores protection automatically."),
                            statusIcon: model.isCaptivePortalActive ? "wifi.exclamationmark" : nil,
                            statusIconColor: model.isCaptivePortalActive ? StatusPalette.amber : nil,
                            reserveTwoLines: true
                        )
                    }
                } trailing: {
                    Button {
                        model.toggleCaptivePortalPause()
                    } label: {
                        Text(model.isCaptivePortalActive
                            ? model.tr("Вернуть защиту", "Restore Now")
                            : model.tr("Пауза 5 мин", "Pause 5 min")
                        )
                        .frame(minWidth: 112)
                    }
                    .disabled(model.isEngineLocked)
                    .help(model.isCaptivePortalActive
                        ? model.tr("Завершить вход и сразу вернуть туннель и Kill Switch", "Finish login and restore tunnel & Kill Switch now")
                        : model.tr("Приостановить туннель и Kill Switch на 5 минут для гостевого Wi‑Fi", "Pause tunnel & Kill Switch for 5 minutes to pass captive Wi‑Fi"))
                }

                CardRow {
                    StatusRowLabel(
                        title: model.tr("Живой замер пингов на открытой вкладке «Маршруты»", "Live Ping Checks While Routes Tab Is Open"),
                        subtitle: model.tr(
                            "Обновляет задержки только пока открыто окно на вкладке «Маршруты» — 0 фоновой нагрузки на батарею.",
                            "Measures latencies only while the window is open on Routes — zero idle battery drain."
                        )
                    )
                } trailing: {
                    NativeTahoeSwitch(
                        isOn: Binding(
                            get: { model.autoPingEnabled },
                            set: { model.setAutoPingEnabled($0) }
                        )
                    )
                }

                if model.autoPingEnabled {
                    CardRow {
                        StatusRowLabel(
                            title: model.tr("Интервал живого замера", "Live Ping Interval"),
                            subtitle: model.tr("Как часто обновлять индикаторы пинга на открытой вкладке «Маршруты».", "How often latencies refresh while viewing Routes.")
                        )
                    } trailing: {
                        Picker(selection: Binding(
                            get: { model.autoPingInterval },
                            set: { model.setAutoPingInterval($0) }
                        )) {
                            ForEach([30, 60, 120, 300], id: \.self) { sec in
                                if sec < 60 {
                                    Text("\(sec) \(model.tr("с", "s"))").tag(sec)
                                } else {
                                    Text("\(sec / 60) \(model.tr("мин", "min"))").tag(sec)
                                }
                            }
                        } label: {
                            EmptyView()
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                }

                CardRow {
                    StatusRowLabel(
                        title: model.tr("Автообновление подписок VPN (каждые 6 ч)", "Auto-Refresh VPN Subscriptions (Every 6h)"),
                        subtitle: model.tr(
                            "Обновляет узлы в фоне каждые 6 часов и при блокировке провайдера повторяет загрузку через локальный туннель.",
                            "Refreshes subscription pools every 6 hours in the background and retries through the tunnel if blocked."
                        )
                    )
                } trailing: {
                    NativeTahoeSwitch(
                        isOn: Binding(get: { model.autoRefreshSubEnabled }, set: { model.setAutoRefreshSubEnabled($0) })
                    )
                }

                CardRow {
                    StatusRowLabel(
                        title: model.tr("Очищенные базы правил и GeoIP", "Clean Rule-Sets & GeoIP"),
                        subtitle: rulesSyncedSub,
                        infoMessage: model.tr(
                            "Скрипт rules_sync.py компилирует локальные наборы .srs/.mrs/.yaml для направлений РФ, РБ и АЗ с очисткой от IP-чекеров (ipify, 2ip) и лишних банковских исключений (включая raschet.by).",
                            "rules_sync.py compiles local .srs/.mrs/.yaml sets for RU, BY, and AZ while stripping IP-checkers (ipify, 2ip) and banking false positives (incl. raschet.by)."
                        ),
                        statusIcon: model.rulesLastUpdatedDate == nil ? "exclamationmark.triangle.fill" : "checkmark.circle.fill",
                        statusIconColor: model.rulesLastUpdatedDate == nil ? StatusPalette.amber : StatusPalette.green
                    )
                } trailing: {
                    HStack(spacing: 8) {
                        Picker(selection: Binding(
                            get: { [0, 6, 12, 24, 168].contains(store.config.rulesAutoSyncHours) ? store.config.rulesAutoSyncHours : 6 },
                            set: {
                                store.config.rulesAutoSyncHours = $0
                                store.save()
                            }
                        )) {
                            Text(model.tr("Вручную", "Manual")).tag(0)
                            Text(model.tr("Раз в 6 ч", "Every 6h")).tag(6)
                            Text(model.tr("Раз в 12 ч", "Every 12h")).tag(12)
                            Text(model.tr("Раз в 24 ч", "Every 24h")).tag(24)
                            Text(model.tr("Раз в неделю", "Weekly")).tag(168)
                        } label: {
                            EmptyView()
                        }
                        .labelsHidden()
                        .fixedSize()

                        Button {
                            model.syncRulesNow(silent: false)
                        } label: {
                            HStack(spacing: 5) {
                                if model.isBusy("rules_sync") { SmallSpinnerView() }
                                Text(model.tr("Обновить базы", "Sync Lists"))
                            }
                        }
                        .disabled(model.isBusy("rules_sync") || model.isEngineLocked)
                        .fixedSize()
                        .help(model.tr("Скачать и пересобрать чистые базы правил сейчас", "Download and compile clean rule lists now"))
                    }
                }
            } header: {
                SectionHeaderText(model.tr("Системное ядро, Wi‑Fi и расписание проверок", "Routing Core, Captive Wi‑Fi & Sync Schedule"))
            }

            // Section 3: Background Daemons & Core Config Rebuild
            Section {
                let daemonsReady = model.coreDaemonInstalled && model.wdInstalled && !model.wdLegacy
                depUpdateRow(
                    model.tr("Фоновые службы · туннель и Kill Switch", "System Daemons · Tunnel & Kill Switch"),
                    sub: daemonsReady
                        ? "\(model.clashSettingsSubtitle) · \(model.wdStatusText)"
                        : model.tr("Устанавливаются автоматически для работы без окон и пароля (core + killswitch + healthcheck).", "Installed automatically for headless passwordless operation (core + killswitch + healthcheck)."),
                    info: model.tr(
                        "Системные службы LaunchDaemon:\n• local.shytokryto.core — запускает ядро туннеля (0 окон).\n• local.shytokryto.killswitch — строгий экран в якоре pf (com.apple/shytokryto).\n• local.shytokryto.healthcheck — проверка целостности при пробуждении и загрузке.",
                        "macOS root LaunchDaemons:\n• local.shytokryto.core — headless tunnel runner.\n• local.shytokryto.killswitch — Strict Lockdown pf anchor (com.apple/shytokryto).\n• local.shytokryto.healthcheck — integrity check at wake/boot."
                    ),
                    icon: daemonsReady ? (model.wdFrozen ? "xmark.circle.fill" : "checkmark.circle.fill") : "exclamationmark.triangle.fill",
                    color: daemonsReady ? (model.wdFrozen ? StatusPalette.red : StatusPalette.green) : StatusPalette.amber,
                    btn: daemonsReady ? model.tr("Переустановить", "Reinstall") : model.tr("Установить", "Install"),
                    disabled: runner.isRunning || model.isEngineLocked
                ) {
                    model.installSystemDaemonsInApp(startAfterInstall: !daemonsReady)
                }

                CardRow {
                    StatusRowLabel(
                        title: model.tr("Конфигурация маршрутизации", "Routing Configuration"),
                        subtitle: model.yamlSyncSubtitle,
                        infoMessage: model.tr(
                            "Сверяет активный профиль, подписки, ключи VPS, игры и правила с рабочими конфигами sing-box.json и mihomo.yaml и обновляет профили на VPS.",
                            "Reconciles active profile, subscriptions, VPS keys, games, and rules into sing-box.json & mihomo.yaml and syncs VPS profiles."
                        ),
                        statusIcon: model.yamlSyncState == .upToDate ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
                        statusIconColor: model.yamlSyncState == .upToDate ? StatusPalette.green : StatusPalette.amber
                    )
                } trailing: {
                    Button(model.tr("Пересобрать", "Rebuild")) {
                        model.applyConfigStoreToClashMi()
                    }
                    .disabled(model.isEngineLocked)
                    .fixedSize()
                    .help(model.tr("Пересобрать конфиги sing-box.json и mihomo.yaml", "Rebuild sing-box.json and mihomo.yaml configs"))
                }

                CardRow {
                    let _ = logsRefreshTick
                    StatusRowLabel(
                        title: model.tr("Локальные логи на Mac", "Local Mac Logs"),
                        subtitle: model.localLogsSubtitle(),
                        infoMessage: model.tr(
                            "Системный журнал /var/log/shytokryto-core.log (0600, ограничен 5 МБ) и фоновый ~/Library/Logs/shytokryto-healthcheck.log хранят только сообщения уровня error; Fake-IP работает исключительно в RAM (store-fake-ip: false).",
                            "System log /var/log/shytokryto-core.log (0600, capped at 5 MB) and ~/Library/Logs/shytokryto-healthcheck.log record error-level messages only; Fake-IP stays RAM-only (store-fake-ip: false)."
                        )
                    )
                } trailing: {
                    HStack(spacing: 8) {
                        Button(model.tr("Показать", "Reveal")) {
                            model.revealLocalLogsInFinder()
                        }
                        .fixedSize()
                        .help(model.tr("Показать файлы локальных логов в Finder", "Reveal local log files in Finder"))

                        Button {
                            model.clearLocalLogs {
                                logsRefreshTick &+= 1
                            }
                        } label: {
                            HStack(spacing: 5) {
                                if model.isBusy("clear_logs") { SmallSpinnerView(size: 11, controlSize: .small) }
                                Text(model.tr("Очистить", "Clear"))
                            }
                        }
                        .disabled(model.isBusy("clear_logs"))
                        .fixedSize()
                        .help(model.tr("Очистить локальные логи ядра и фоновых проверок", "Truncate local core and healthcheck logs"))
                    }
                }
            } header: {
                SectionHeaderText(model.tr("Фоновые службы", "Background Daemons"))
            }

            // Section 4: Application Updates (GitHub Releases Self-Updater)
            Section {
                if !appUpdater.status.duplicateAppWarningPath.isEmpty {
                    CardRow {
                        StatusRowLabel(
                            title: model.tr("Обнаружена вторая копия shytokryto.app", "Duplicate shytokryto.app Copy Detected"),
                            subtitle: model.tr(
                                "Найден дубликат: \(appUpdater.status.duplicateAppWarningPath). Рекомендуется держать только одну копию в /Applications/shytokryto.app, чтобы автообновление не конфликтовало.",
                                "Duplicate found at \(appUpdater.status.duplicateAppWarningPath). Keep a single copy in /Applications/shytokryto.app to avoid update conflicts."
                            ),
                            statusIcon: "exclamationmark.triangle.fill",
                            statusIconColor: StatusPalette.amber
                        )
                    }
                }

                CardRow {
                    let st = appUpdater.status
                    let appSub: String = {
                        if appUpdater.isUpdating {
                            return model.tr("Загрузка релиза, проверка SHA-256 и атомарное обновление…", "Downloading release, verifying SHA-256 & swapping app…")
                        }
                        if appUpdater.isChecking {
                            return model.tr("Проверяю свежий релиз в GitHub…", "Checking latest release on GitHub…")
                        }
                        if !st.errorMessage.isEmpty {
                            return st.errorMessage
                        }
                        if st.hasUpdate {
                            let auth = st.authMethodUsed.isEmpty ? "" : " · \(st.authMethodUsed)"
                            return model.tr("Доступна версия \(st.latestVersion) (установлена \(st.currentVersion))\(auth)", "Version \(st.latestVersion) available (installed \(st.currentVersion))\(auth)")
                        }
                        if !st.latestVersion.isEmpty {
                            let ts = model.formatShortDate(st.lastCheckedAt).map { " · \($0)" } ?? ""
                            return model.tr("Актуальна (\(st.currentVersion))\(ts)", "Up to date (\(st.currentVersion))\(ts)")
                        }
                        return model.tr("Установлена версия \(st.currentVersion) · репозиторий: \(store.config.updateRepo)", "Installed v\(st.currentVersion) · repository: \(store.config.updateRepo)")
                    }()
                    StatusRowLabel(
                        title: model.tr("Приложение shytokryto · GitHub Releases", "shytokryto App · GitHub Releases"),
                        subtitle: appSub,
                        infoMessage: model.tr(
                            "Обновление загружается внутри активного туннеля с GitHub Releases (поддерживаются публичные и приватные репозитории через `gh` CLI или PAT-токен в `SecretsVault`), проверяется по SHA-256, прогоняет миграцию схемы `shytokryto migrate` и атомарно заменяет `.app` без остановки Kill Switch.",
                            "Downloads releases over the active tunnel (supports public and private repos via `gh` CLI or `SecretsVault` token), verifies SHA-256, runs `shytokryto migrate`, and swaps `.app` atomically without dropping Kill Switch."
                        ),
                        statusIcon: !appUpdater.status.errorMessage.isEmpty
                            ? "exclamationmark.triangle.fill"
                            : (appUpdater.status.hasUpdate ? "arrow.down.circle.fill" : (appUpdater.status.lastCheckedAt != nil ? "checkmark.circle.fill" : nil)),
                        statusIconColor: !appUpdater.status.errorMessage.isEmpty
                            ? StatusPalette.amber
                            : (appUpdater.status.hasUpdate ? Color.accentColor : (appUpdater.status.lastCheckedAt != nil ? StatusPalette.green : nil))
                    )
                } trailing: {
                    HStack(spacing: 8) {
                        Button(showUpdateRepoConfig ? model.tr("Скрыть", "Hide") : model.tr("Источник", "Source")) {
                            if showUpdateRepoConfig {
                                didAuthUpdateRepoSection = false
                                withAnimation(.snappy(duration: 0.2)) { showUpdateRepoConfig = false }
                            } else {
                                runWithOwnerAuthIfNeeded(
                                    model.tr("Подтверди доступ к настройкам репозитория и токена обновлений", "Authenticate to view & edit update repository and token")
                                ) {
                                    didAuthUpdateRepoSection = true
                                    updateRepoDraft = store.config.updateRepo
                                    updateTokenDraft = store.config.githubUpdateToken
                                    withAnimation(.snappy(duration: 0.2)) { showUpdateRepoConfig = true }
                                }
                            }
                        }
                        .help(model.tr("Настроить репозиторий GitHub и токен для обновлений", "Configure GitHub repository & token for updates"))

                        Button {
                            appUpdater.checkForUpdates(configStore: store, lang: model.lang, silent: false)
                        } label: {
                            HStack(spacing: 5) {
                                if appUpdater.isChecking { SmallSpinnerView() }
                                Text(model.tr("Проверить", "Check"))
                            }
                        }
                        .disabled(appUpdater.isChecking || appUpdater.isUpdating)
                        .help(model.tr("Проверить наличие новой версии приложения на GitHub", "Check GitHub Releases for a newer app version"))

                        if appUpdater.status.hasUpdate {
                            Button {
                                appUpdater.applyUpdateFromGitHub(configStore: store, appState: model, lang: model.lang) { _, msg in
                                    model.showToast(msg)
                                }
                            } label: {
                                HStack(spacing: 5) {
                                    if appUpdater.isUpdating { SmallSpinnerView() }
                                    Text(model.tr("Обновить", "Update"))
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(appUpdater.isUpdating || runner.isRunning || model.isEngineLocked)
                            .help(model.tr("Скачать, проверить SHA-256 и установить обновление приложения", "Download, verify SHA-256 & install app update"))
                        }
                    }
                }

                if showUpdateRepoConfig {
                    CardRow {
                        Text(model.tr("Репозиторий GitHub (owner/repo)", "GitHub Repository (owner/repo)"))
                    } trailing: {
                        TextField("", text: $updateRepoDraft, prompt: Text("owner/shytokryto"))
                            .textFieldStyle(.plain)
                            .multilineTextAlignment(.trailing)
                            .frame(minWidth: 180, maxWidth: 250)
                    }

                    CardRow {
                        StatusRowLabel(
                            title: model.tr("Использовать авторизацию `gh` CLI (для приватных репо)", "Use `gh` CLI Auth (for Private Repos)"),
                            subtitle: model.tr("Подхватывает локальную сессию GitHub CLI без ввода токена вручную.", "Uses your local GitHub CLI login without pasting a PAT.")
                        )
                    } trailing: {
                        NativeTahoeSwitch(
                            isOn: Binding(
                                get: { store.config.privateRepoUseGhCli },
                                set: { newVal in
                                    let applySwitch = {
                                        store.config.privateRepoUseGhCli = newVal
                                        store.save()
                                    }
                                    if didAuthUpdateRepoSection || !store.config.requireBiometricAuth {
                                        applySwitch()
                                    } else {
                                        runWithOwnerAuthIfNeeded(
                                            model.tr("Подтверди изменение способа авторизации обновлений", "Authenticate to change update authorization method")
                                        ) {
                                            didAuthUpdateRepoSection = true
                                            applySwitch()
                                        }
                                    }
                                }
                            )
                        )
                    }

                    CardRow {
                        Text(model.tr("Токен GitHub PAT (в SecretsVault, опц.)", "GitHub PAT Token (SecretsVault, opt.)"))
                    } trailing: {
                        SecureField("", text: $updateTokenDraft, prompt: Text("github_pat_..."))
                            .textFieldStyle(.plain)
                            .multilineTextAlignment(.trailing)
                            .frame(minWidth: 180, maxWidth: 250)
                    }

                    CardRow {
                        Text(model.tr("Автопроверка обновлений", "Auto-Check Interval"))
                    } trailing: {
                        HStack(spacing: 10) {
                            Picker(selection: Binding(
                                get: { store.config.autoCheckAppUpdatesHours },
                                set: {
                                    store.config.autoCheckAppUpdatesHours = $0
                                    store.save()
                                }
                            )) {
                                Text(model.tr("Выкл", "Off")).tag(0)
                                Text(model.tr("Раз в 6 ч", "Every 6h")).tag(6)
                                Text(model.tr("Раз в 12 ч", "Every 12h")).tag(12)
                                Text(model.tr("Раз в 24 ч", "Every 24h")).tag(24)
                                Text(model.tr("Раз в неделю", "Weekly")).tag(168)
                            } label: {
                                EmptyView()
                            }
                            .labelsHidden()
                            .fixedSize()

                            Button(model.tr("Сохранить", "Save")) {
                                let commitUpdateSettings = {
                                    store.config.updateRepo = updateRepoDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                                    store.config.githubUpdateToken = updateTokenDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                                    store.save()
                                    didAuthUpdateRepoSection = false
                                    showUpdateRepoConfig = false
                                    model.showToast(model.tr("Параметры обновлений сохранены", "Update settings saved"))
                                }
                                if didAuthUpdateRepoSection || !store.config.requireBiometricAuth {
                                    commitUpdateSettings()
                                } else {
                                    runWithOwnerAuthIfNeeded(
                                        model.tr("Подтверди сохранение настроек источника обновлений", "Authenticate to save update source settings")
                                    ) {
                                        commitUpdateSettings()
                                    }
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .help(model.tr("Сохранить настройки источника обновлений GitHub", "Save GitHub updates source configuration"))
                        }
                    }
                }
            } header: {
                SectionHeaderText(model.tr("Обновления приложения", "App Updates"))
            }

            // Section 5: Zero-Leak Component Updates
            Section {
                let lastDepCheckNote: String = {
                    if let dt = model.formatShortDate(model.lastUpdateCheckDate) {
                        return model.tr(" · Последняя проверка: \(dt)", " · Last checked: \(dt)")
                    }
                    return model.tr(" · Ещё не проверялось", " · Not checked yet")
                }()
                CardRow {
                    StatusRowLabel(
                        title: model.tr("Безутечное обновление компонентов", "Zero-Leak Component Updates"),
                        subtitle: model.tr("Сверяет свежие версии sing-box, mihomo и LuLu через защищённый туннель (обход через Homebrew заблокирован).", "Checks sing-box, mihomo & LuLu releases over protected tunnel (Homebrew bypass pinned).") + lastDepCheckNote,
                        infoMessage: model.tr(
                            "Пакеты закреплены через brew pin и HOMEBREW_FORBIDDEN_*, чтобы случайный `brew upgrade` не разорвал активный туннель и не раскрыл IP. Обновление отсюда скачивает пакеты внутри туннеля и меняет бинарники под защитой Kill Switch.",
                            "Packages are pinned via brew pin & HOMEBREW_FORBIDDEN_* so casual `brew upgrade` never kills an active tunnel. Updating here downloads over the tunnel and swaps binaries safely under Kill Switch."
                        )
                    )
                } trailing: {
                    Button(action: { model.checkDependencyUpdates(silent: false) }) {
                        HStack(spacing: 5) {
                            if model.isBusy("dep_check") { SmallSpinnerView() }
                            Text(model.tr("Проверить версии", "Check Versions"))
                        }
                    }
                    .disabled(model.isBusy("dep_check"))
                    .fixedSize()
                    .help(model.tr("Проверить свежие версии sing-box, mihomo и LuLu", "Check latest versions of sing-box, mihomo, and LuLu"))
                }

                depUpdateRow(
                    "mihomo",
                    sub: model.mihomoUpdateSubtitle,
                    info: model.tr(
                        "Основное ядро по умолчанию на Mac (mixed TUN, VLESS Reality Vision 443/tcp или XHTTP 8443/tcp + Hysteria2, авто-фоллбек 25 с), совместимое с RabbitHole, Clash Mi и роутерами.",
                        "Primary default engine on Mac (mixed TUN, VLESS Reality Vision 443/tcp or XHTTP 8443/tcp + Hysteria2, 25s auto-fallback) compatible with RabbitHole, Clash Mi, and routers."
                    ),
                    icon: !model.mihomoInstalled ? "arrow.down.circle" : (model.mihomoUpdateAvailable ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"),
                    color: !model.mihomoInstalled ? .accentColor : (model.mihomoUpdateAvailable ? StatusPalette.amber : StatusPalette.green),
                    btn: !model.mihomoInstalled ? model.tr("Установить", "Install") : model.tr("Обновить", "Update"),
                    disabled: (model.mihomoInstalled && !model.mihomoUpdateAvailable) || runner.isRunning || model.isEngineLocked || model.isBusy("dep_update")
                ) {
                    model.updateDependencyInApp("mihomo")
                }

                depUpdateRow(
                    "sing-box",
                    sub: model.singBoxUpdateSubtitle,
                    info: model.tr(
                        "Альтернативное ядро маршрутизации (VLESS Reality Vision 443/tcp + Hysteria2), совместимое с SFI/SFA, Apple TV и роутерами OpenWrt/Keenetic.",
                        "Alternative routing engine (VLESS Reality Vision 443/tcp + Hysteria2) compatible with SFI/SFA, Apple TV, and OpenWrt/Keenetic routers."
                    ),
                    icon: !model.singBoxInstalled ? "arrow.down.circle" : (model.singBoxUpdateAvailable ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"),
                    color: !model.singBoxInstalled ? .secondary : (model.singBoxUpdateAvailable ? StatusPalette.amber : StatusPalette.green),
                    btn: !model.singBoxInstalled ? model.tr("Установить", "Install") : model.tr("Обновить", "Update"),
                    disabled: (model.singBoxInstalled && !model.singBoxUpdateAvailable) || runner.isRunning || model.isEngineLocked || model.isBusy("dep_update")
                ) {
                    model.updateDependencyInApp("sing-box")
                }

                depUpdateRow(
                    "LuLu Firewall",
                    sub: model.luluUpdateSubtitle,
                    info: model.tr(
                        "Открытый межсетевой экран уровня приложений от Objective‑See (третий независимый слой защиты macOS).",
                        "Open-source per-application macOS firewall by Objective‑See (third independent defense layer)."
                    ),
                    icon: !model.luluInstalled ? "arrow.down.circle" : (model.luluUpdateAvailable ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"),
                    color: !model.luluInstalled ? .secondary : (model.luluUpdateAvailable ? StatusPalette.amber : StatusPalette.green),
                    btn: !model.luluInstalled ? model.tr("Установить", "Install") : model.tr("Обновить", "Update"),
                    disabled: (model.luluInstalled && !model.luluUpdateAvailable) || runner.isRunning || model.isEngineLocked || model.isBusy("dep_update")
                ) {
                    model.updateDependencyInApp("lulu")
                }
            } header: {
                SectionHeaderText(model.tr("Обновления компонентов", "Component Updates"))
            }

            // Section 6: Full System Backups & Migration (2 Dedicated Rows)
            Section {
                CardRow {
                    StatusRowLabel(
                        title: model.tr("Создать резервную копию", "Export System Backup"),
                        subtitle: model.tr(
                            "Сохраняет все профили, подписки, правила, игры, ключи из SecretsVault и глобальные настройки. При задании пароля файл шифруется AES-256-GCM (PBKDF2-SHA256, 210k).",
                            "Exports all profiles, subscriptions, rules, games, SecretsVault keys, and global settings. Optionally encrypted with AES-256-GCM (PBKDF2-SHA256, 210k)."
                        )
                    )
                } trailing: {
                    Button(model.tr("Экспорт", "Export")) {
                        runWithOwnerAuthIfNeeded(
                            model.tr("Подтверди экспорт резервной копии (содержит секреты SecretsVault)", "Authenticate to export full backup (contains SecretsVault keys)")
                        ) {
                            if let pw = askOptionalBackupPassword(lang: model.lang, forImport: false) {
                                store.exportFullSystemBackup(appState: model, password: pw)
                            }
                        }
                    }
                    .buttonStyle(.bordered)
                    .fixedSize()
                    .help(model.tr("Экспортировать все профили, подписки и ключи в файл", "Export all profiles, subscriptions, and vault keys"))
                }

                CardRow {
                    StatusRowLabel(
                        title: model.tr("Восстановить из резервной копии", "Restore from System Backup"),
                        subtitle: model.tr(
                            "Импортирует профили, подписки и ключи из сохранённого JSON или зашифрованного контейнера на другом или чистом Mac.",
                            "Imports profiles, subscriptions, and keys from a saved JSON or encrypted container onto a new or clean Mac."
                        )
                    )
                } trailing: {
                    Button(model.tr("Импорт", "Import")) {
                        runWithOwnerAuthIfNeeded(
                            model.tr("Подтверди восстановление системы из резервной копии", "Authenticate to restore system from backup")
                        ) {
                            let imported = store.importFullSystemBackup(appState: model) {
                                askOptionalBackupPassword(lang: model.lang, forImport: true)
                            }
                            if imported {
                                authLock.setProtectionEnabled(store.config.requireBiometricAuth)
                            }
                        }
                    }
                    .buttonStyle(.bordered)
                    .fixedSize()
                    .help(model.tr("Восстановить все профили и ключи из файла резервной копии", "Restore all profiles & keys from a backup file"))
                }
            } header: {
                SectionHeaderText(model.tr("Резервная копия и перенос на другой Mac", "Backup & Transfer to Another Mac"))
            }

            // Section 7: CLI, Local MCP & AI Assistant Context
            let cliStatus = model.cliMcpStatus
            let cliReady = (cliStatus?.cliInstalled == true && cliStatus?.pathConfigured == true)
            let launcherPath = cliStatus?.launcherPath ?? "~/.local/bin/shytokryto"
            let clientsList = cliStatus?.clients ?? []
            let connectedClientsCount = clientsList.filter { $0.connected }.count
            let detectedClientsCount = clientsList.filter { $0.detected }.count

            Section {
                CardRow {
                    StatusRowLabel(
                        title: model.tr("Командная строка (CLI) и PATH", "Command Line (CLI) & PATH"),
                        subtitle: cliReady
                            ? model.tr("Установлена: \(launcherPath) · ~/.zshrc настроен (34 команды, --json).", "Installed: \(launcherPath) · ~/.zshrc PATH ready (34 commands, --json).")
                            : (cliStatus?.cliInstalled == true
                                ? model.tr("Бинарник есть (\(launcherPath)), но ~/.local/bin отсутствует в PATH (~/.zshrc).", "Launcher exists (\(launcherPath)), but ~/.local/bin is missing from PATH (~/.zshrc).")
                                : model.tr("Установит лаунчер \(launcherPath) и добавит PATH в ~/.zshrc.", "Installs \(launcherPath) launcher and adds PATH to ~/.zshrc.")),
                        statusIcon: cliStatus == nil ? "clock" : (cliReady ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"),
                        statusIconColor: cliStatus == nil ? .secondary : (cliReady ? StatusPalette.green : StatusPalette.amber)
                    )
                } trailing: {
                    HStack(spacing: 8) {
                        if cliStatus?.cliInstalled == true {
                            Button(model.tr("Путь", "Path")) {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(launcherPath, forType: .string)
                                model.showToast(model.tr("Путь к CLI скопирован", "CLI path copied"))
                            }
                            .buttonStyle(.bordered)
                            .fixedSize()
                            .help(model.tr("Скопировать путь \(launcherPath)", "Copy \(launcherPath)"))
                        }
                        Button {
                            model.installCliFromApp()
                        } label: {
                            HStack(spacing: 5) {
                                if model.isInstallingCli { SmallSpinnerView(size: 11, controlSize: .small) }
                                Text(cliReady ? model.tr("Обновить", "Reinstall") : model.tr("Установить", "Install"))
                            }
                        }
                        .buttonStyle(.bordered)
                        .disabled(model.isInstallingCli || runner.isRunning || model.isEngineLocked)
                        .fixedSize()
                    }
                }

                CardRow {
                    StatusRowLabel(
                        title: model.tr("Локальный stdio MCP (31 инструмент)", "Local stdio MCP (31 Tools)"),
                        subtitle: connectedClientsCount > 0
                            ? model.tr("Подключено клиентов: \(connectedClientsCount) из \(clientsList.count). Нулевая нагрузка в простое, без выдачи секретов.", "Connected to \(connectedClientsCount) of \(clientsList.count) clients. Zero idle overhead, no raw secrets exposed.")
                            : (detectedClientsCount > 0
                                ? model.tr("Найдено клиентов ИИ: \(detectedClientsCount). Подключи в 1 клик или скопируй JSON-сниппет.", "Detected \(detectedClientsCount) AI client(s). Connect in 1 click or copy the JSON config.")
                                : model.tr("Запускается ИИ-клиентом по требованию (`shytokryto mcp`) с нулевой нагрузкой в простое.", "Launched on demand by AI clients (`shytokryto mcp`) with zero idle overhead.")),
                        statusIcon: connectedClientsCount > 0 ? "checkmark.circle.fill" : "circle.dashed",
                        statusIconColor: connectedClientsCount > 0 ? StatusPalette.green : .secondary
                    )
                } trailing: {
                    HStack(spacing: 8) {
                        Button(model.tr("Копировать JSON", "Copy JSON")) {
                            let expandedLauncher = (launcherPath as NSString).expandingTildeInPath
                            let escPath = expandedLauncher
                                .replacingOccurrences(of: "\\", with: "\\\\")
                                .replacingOccurrences(of: "\"", with: "\\\"")
                            let mcpJson = """
                            {
                              "mcpServers": {
                                "shytokryto": {
                                  "command": "\(escPath)",
                                  "args": ["mcp"]
                                }
                              }
                            }
                            """
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(mcpJson, forType: .string)
                            model.showToast(model.tr("Конфиг MCP скопирован в буфер", "MCP JSON config copied"))
                        }
                        .buttonStyle(.bordered)
                        .fixedSize()
                        .help(model.tr("Скопировать универсальный JSON-конфиг MCP", "Copy universal MCP JSON snippet"))

                        Button {
                            withAnimation(.snappy(duration: 0.2)) {
                                showMcpClientsList.toggle()
                            }
                            model.refreshCliAndMcpStatus()
                        } label: {
                            HStack(spacing: 4) {
                                Text(model.tr("Клиенты", "Clients"))
                                Image(systemName: showMcpClientsList ? "chevron.up" : "chevron.down")
                                    .font(.caption.weight(.semibold))
                            }
                        }
                        .buttonStyle(.bordered)
                        .fixedSize()
                    }
                }

                if showMcpClientsList {
                    if clientsList.isEmpty {
                        CardRow {
                            HStack(spacing: 8) {
                                SmallSpinnerView(size: 13, controlSize: .small)
                                Text(model.tr("Загрузка списка клиентов MCP…", "Loading MCP clients…"))
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    ForEach(clientsList) { client in
                        let isBusyClient = (model.mcpBusyClientId == client.id)
                        let displayPath = (client.configPath as NSString).abbreviatingWithTildeInPath
                        CardRow {
                            StatusRowLabel(
                                title: client.name,
                                subtitle: client.connected
                                    ? model.tr("Подключён · \(displayPath)", "Connected · \(displayPath)")
                                    : (client.detected
                                        ? model.tr("Найден на Mac · не подключён", "Detected on Mac · not connected")
                                        : model.tr("Не найден (\(displayPath))", "Not detected (\(displayPath))")),
                                statusIcon: client.connected ? "checkmark.circle.fill" : (client.detected ? "plus.circle.fill" : "minus.circle"),
                                statusIconColor: client.connected ? StatusPalette.green : (client.detected ? Color.accentColor : .secondary)
                            )
                        } trailing: {
                            Button {
                                model.toggleMcpClient(client.id, connect: !client.connected)
                            } label: {
                                HStack(spacing: 5) {
                                    if isBusyClient { SmallSpinnerView(size: 11, controlSize: .small) }
                                    Text(client.connected ? model.tr("Отключить", "Disconnect") : model.tr("Подключить", "Connect"))
                                }
                            }
                            .buttonStyle(.bordered)
                            .disabled(isBusyClient || model.mcpBusyClientId != nil || model.isInstallingCli || runner.isRunning || model.isEngineLocked)
                            .fixedSize()
                        }
                    }
                }

                CardRow {
                    StatusRowLabel(
                        title: model.tr("Промпт с полной документацией для ИИ-агента", "Full Prompt for AI Coding Agents"),
                        subtitle: model.tr(
                            "Содержит всю архитектуру v0.1.1, CLI/MCP-справочник, песочницу, Kill Switch, стек VPS и правила безопасности (без твоих личных ключей).",
                            "Full v0.1.1 architecture, CLI/MCP reference, sandbox rule, Kill Switch, VPS stack, and safety invariants (zero secrets)."
                        )
                    )
                } trailing: {
                    Button(model.tr("Скопировать", "Copy")) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(aiAssistantPrompt, forType: .string)
                        model.showToast(model.tr("Инструкция для ИИ-ассистента скопирована", "AI assistant prompt copied"))
                    }
                    .buttonStyle(.bordered)
                    .fixedSize()
                    .help(model.tr("Скопировать контекст shytokryto для ИИ-ассистента", "Copy shytokryto system context prompt for AI assistants"))
                }
            } header: {
                SectionHeaderText(model.tr("CLI, MCP и ИИ-ассистенты", "CLI, MCP & AI Assistants"))
            }

            // Section 8: Reset This Mac & Full Uninstall
            Section {
                CardRow {
                    StatusRowLabel(
                        title: model.tr("Сбросить настройки этого Mac", "Reset This Mac"),
                        subtitle: model.tr(
                            "Отзывает только профили этого Mac на VPS (сам VPS и другие компьютеры останутся целы), останавливает туннель и Kill Switch, очищает SecretsVault и возвращает к экрану приветствия.",
                            "Revokes only this Mac's synced profiles on your VPS (leaving the VPS & other Macs intact), stops the tunnel and Kill Switch, wipes SecretsVault, and returns to Welcome setup."
                        )
                    )
                } trailing: {
                    Button(model.tr("Сбросить…", "Reset…")) {
                        model.resetThisMacConfiguration()
                    }
                    .buttonStyle(.bordered)
                    .fixedSize()
                    .disabled(model.isEngineLocked || runner.isRunning)
                }

                CardRow {
                    StatusRowLabel(
                        title: model.tr("Полностью удалить shytokryto с Mac", "Uninstall shytokryto from Mac"),
                        subtitle: model.tr(
                            "Отзывает профили этого Mac на VPS (сам сервер останется в целости), удаляет службы, Kill Switch (pf), LaunchAgent, политики браузеров, запреты обновлений ПО (brew pin и HOMEBREW_FORBIDDEN_*), ключи и приложение.",
                            "Revokes this Mac's profiles on VPS (leaving VPS intact), removes LaunchDaemons, pf Kill Switch, LaunchAgent, browser policies, software update locks (brew pin & HOMEBREW_FORBIDDEN_*), vault, CLI, and app bundle."
                        )
                    )
                } trailing: {
                    Button(model.tr("Удалить…", "Uninstall…")) {
                        model.fullRollbackEverything()
                    }
                    .buttonStyle(.bordered)
                    .tint(.red)
                    .fixedSize()
                    .disabled(model.isEngineLocked || runner.isRunning)
                }
            } header: {
                SectionHeaderText(model.tr("Сброс и удаление", "Reset & Uninstall"))
            }

            if runner.isRunning || !runner.outputLog.isEmpty {
                Section {
                    if runner.isRunning {
                        CardRow {
                            HStack(spacing: 8) {
                                SmallSpinnerView()
                                Text(runner.currentTitle).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                    }
                    ScrollView {
                        Text(runner.outputLog.isEmpty ? "…" : runner.outputLog)
                            .font(.callout.monospaced())
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    .padding(.horizontal, 6)
                    .frame(maxHeight: 200)
                } header: {
                    SectionHeaderText(model.tr("Журнал выполнения", "Task Output"))
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .onAppear {
            updateRepoDraft = store.config.updateRepo
            updateTokenDraft = store.config.githubUpdateToken
            logsRefreshTick &+= 1
            model.refreshCliAndMcpStatus()
        }
        .onChange(of: authLock.isUnlocked) { _, unlocked in
            if !unlocked {
                showUpdateRepoConfig = false
                didAuthUpdateRepoSection = false
                updateTokenDraft = ""
            }
        }
        .onDisappear {
            showUpdateRepoConfig = false
            didAuthUpdateRepoSection = false
            updateTokenDraft = ""
        }
        .animation(.easeInOut(duration: 0.18), value: model.autoPingEnabled)
        .animation(.easeInOut(duration: 0.18), value: showUpdateRepoConfig)
    }

    private func runWithOwnerAuthIfNeeded(_ reason: String, action: @escaping () -> Void) {
        if store.config.requireBiometricAuth {
            authLock.verifyOwnerOnce(reason: reason) { ok in
                guard ok else { return }
                action()
            }
        } else {
            action()
        }
    }

    private func depUpdateRow(_ title: String, sub: String, info: String? = nil, icon: String, color: Color, btn: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        CardRow {
            StatusRowLabel(title: title, subtitle: sub, infoMessage: info, statusIcon: icon, statusIconColor: color)
        } trailing: {
            Button(btn, action: action)
                .disabled(disabled)
                .fixedSize()
        }
    }
}


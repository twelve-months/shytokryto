// Copyright (c) 2026 twelve-months
// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0

import Cocoa
import SwiftUI

// MARK: - Profile Selector, Parameters, Create/Import Modals, Subscriptions & CLI Modes

struct ProfileImportChecklistView: View {
    @ObservedObject var model: AppState
    @Binding var sections: ProfileImportSections

    var body: some View {
        Section {
            CardRow {
                StatusRowLabel(
                    title: model.tr("Направления и «Запретить DIRECT»", "Directions & Forbid DIRECT"),
                    subtitle: model.tr("Выбранные страны (РФ, РБ, АЗ) и защита от прямого выхода", "Selected countries (RU, BY, AZ) and direct-exit protection")
                )
            } trailing: {
                NativeTahoeSwitch(isOn: $sections.directionsAndForbidDirect)
            }

            CardRow {
                StatusRowLabel(
                    title: model.tr("Маршруты по умолчанию", "Default Routes"),
                    subtitle: model.tr("Стартовые правила для Мира, стран, игр, Push и исключений", "Default paths for World, countries, games, Push & exceptions")
                )
            } trailing: {
                NativeTahoeSwitch(isOn: $sections.defaults)
            }

            CardRow {
                StatusRowLabel(
                    title: model.tr("Список игр", "Games List"),
                    subtitle: model.tr("Пользовательские игры и выбранные маршруты для них", "Configured games and their assigned routes")
                )
            } trailing: {
                NativeTahoeSwitch(isOn: $sections.games)
            }

            CardRow {
                StatusRowLabel(
                    title: model.tr("Пользовательские правила", "Custom Rules"),
                    subtitle: model.tr("Исключения, правила DIRECT и списки блокировки", "Exceptions, DIRECT rules, and block lists")
                )
            } trailing: {
                NativeTahoeSwitch(isOn: $sections.rules)
            }

            CardRow {
                StatusRowLabel(
                    title: model.tr("Отказоустойчивость, антифрод и LAN", "Failover, Anti-Fraud & LAN"),
                    subtitle: model.tr("Авторезерв, блокировка смены IP VPS и исключения локальной сети", "Auto-fallback, strict VPS IP lock, and local network bypass")
                )
            } trailing: {
                NativeTahoeSwitch(isOn: $sections.resilienceAndLan)
            }
        } header: {
            SectionHeaderText(model.tr("Разделы для импорта", "Sections to Import"))
        }
    }
}

struct ProfileCreateSheetView: View {
    @ObservedObject var model: AppState
    @ObservedObject var store: ConfigStore
    @ObservedObject var vps: VPSMonitor
    @Binding var isPresented: Bool

    @State private var nameDraft: String = ""
    @State private var routingMode: RoutingMode = .dual
    @State private var selectedSubIds: Set<UUID> = []
    @State private var importEnabled: Bool = false
    @State private var sourceProfileId: UUID = UUID()
    @State private var importSections = ProfileImportSections()
    @FocusState private var nameFocused: Bool

    private var availableModes: [RoutingMode] {
        var modes: [RoutingMode] = [.vpnOnly]
        if store.config.hasConfiguredVps {
            modes.insert(.vpsOnly, at: 0)
            modes.insert(.dual, at: 0)
        }
        return modes
    }

    private var canCreate: Bool {
        !nameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(model.tr("Новый профиль", "New Profile"))
                    .font(.title3.weight(.semibold))
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 8)

            Form {
                Section {
                    CardRow {
                        Text(model.tr("Название", "Profile Name"))
                            .foregroundStyle(.primary)
                    } trailing: {
                        TextField("", text: $nameDraft, prompt: Text(model.tr("Например: Вега или Поездка", "e.g. Vega or Travel")))
                            .textFieldStyle(.plain)
                            .labelsHidden()
                            .multilineTextAlignment(.trailing)
                            .focused($nameFocused)
                            .padding(.leading, 8)
                            .padding(.vertical, 4)
                            .frame(minWidth: 185, maxWidth: 265)
                    }

                    CardRow {
                        Text(model.tr("Режим работы", "Routing Mode"))
                            .foregroundStyle(.primary)
                    } trailing: {
                        Picker("", selection: $routingMode) {
                            ForEach(availableModes, id: \.self) { m in
                                Text(m.title(model.lang)).tag(m)
                            }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                }

                if routingMode.usesVpn && !store.config.subscriptions.isEmpty {
                    Section {
                        ForEach(store.config.subscriptions) { sub in
                            CardRow {
                                Toggle(
                                    sub.enabled
                                        ? (sub.name.isEmpty ? "VPN" : sub.name)
                                        : "\(sub.name.isEmpty ? "VPN" : sub.name) (\(model.tr("отключена глобально", "disabled globally")))",
                                    isOn: Binding(
                                        get: { selectedSubIds.contains(sub.id) },
                                        set: { on in
                                            if on { selectedSubIds.insert(sub.id) } else { selectedSubIds.remove(sub.id) }
                                        }
                                    )
                                )
                                .toggleStyle(.checkbox)
                                .disabled(!sub.enabled)
                            } trailing: {
                                if !sub.enabled {
                                    Text(model.tr("Выкл", "Off"))
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    } header: {
                        SectionHeaderText(model.tr("Подписки VPN для этого профиля", "VPN Subscriptions for Profile"))
                    } footer: {
                        SectionFooterText(model.tr("Если ни одна не отмечена, используются все включённые подписки.", "If none are checked, all globally enabled subscriptions are used."))
                    }
                }

                if !store.config.profiles.isEmpty {
                    Section {
                        CardRow {
                            Toggle(model.tr("Импортировать настройки из существующего профиля", "Import settings from existing profile"), isOn: $importEnabled)
                                .toggleStyle(.checkbox)
                        }
                        if importEnabled {
                            CardRow {
                                Text(model.tr("Профиль-источник", "Source Profile"))
                            } trailing: {
                                Picker("", selection: $sourceProfileId) {
                                    ForEach(store.config.profiles) { prof in
                                        Text(prof.name).tag(prof.id)
                                    }
                                }
                                .labelsHidden()
                                .fixedSize()
                            }
                        }
                    } header: {
                        SectionHeaderText(model.tr("Начальное заполнение", "Initial Settings"))
                    }
                    if importEnabled {
                        ProfileImportChecklistView(model: model, sections: $importSections)
                    }
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .scrollIndicators(.hidden)
            .frame(minHeight: importEnabled ? 360 : 185, maxHeight: 480)

            Divider()

            HStack(spacing: 10) {
                Spacer()
                Button(model.tr("Отмена", "Cancel")) {
                    isPresented = false
                }
                .keyboardShortcut(.cancelAction)
                .help(model.tr("Закрыть без создания профиля (Esc)", "Close without creating profile (Esc)"))

                Button(model.tr("Создать", "Create")) {
                    let allEnabledIds = Set(store.config.subscriptions.filter(\.enabled).map(\.id))
                    let chosenSubs: [UUID] = (!allEnabledIds.isEmpty && selectedSubIds.isSuperset(of: allEnabledIds))
                        ? []
                        : store.config.subscriptions.filter { selectedSubIds.contains($0.id) }.map(\.id)
                    let srcId: UUID? = importEnabled ? sourceProfileId : nil
                    let _ = store.createProfile(
                        name: nameDraft,
                        routingMode: routingMode,
                        enabledSubscriptionIds: chosenSubs,
                        importFromId: srcId,
                        sections: importSections
                    )
                    if store.config.hasConfiguredVps {
                        vps.pushSubgenStateToVPS(configStore: store, appState: nil)
                    }
                    model.showToast(model.tr("Профиль создан и открыт для настройки", "Profile created and selected for editing"))
                    isPresented = false
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!canCreate)
                .help(model.tr("Создать профиль маршрутизации и открыть его параметры", "Create routing profile and open it"))
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
        .buttonBorderShape(.capsule)
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear {
            nameDraft = store.config.autoGenerateProfileName
                ? store.suggestShortProfileName(lang: model.lang)
                : ""
            routingMode = availableModes.first ?? .vpnOnly
            selectedSubIds = Set(store.config.subscriptions.filter(\.enabled).map(\.id))
            sourceProfileId = store.config.activeProfileId
            importEnabled = store.config.profiles.count >= 1
            DispatchQueue.main.async {
                nameFocused = true
            }
        }
    }
}

struct ProfileImportSheetView: View {
    @ObservedObject var model: AppState
    @ObservedObject var store: ConfigStore
    @ObservedObject var vps: VPSMonitor
    @Binding var isPresented: Bool

    @State private var sourceProfileId: UUID = UUID()
    @State private var importSections = ProfileImportSections()

    private var otherProfiles: [RoutingProfile] {
        store.config.profiles.filter { $0.id != store.config.selectedProfileId }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(model.tr("Импорт параметров в «\(store.config.selectedProfile.name)»", "Import Settings into “\(store.config.selectedProfile.name)”"))
                    .font(.title3.weight(.semibold))
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 8)

            Form {
                if otherProfiles.isEmpty {
                    CardRow {
                        Text(model.tr("Сначала создай второй профиль, чтобы импортировать из него настройки.", "Create a second profile first before importing settings."))
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Section {
                        CardRow {
                            Text(model.tr("Профиль-источник", "Source Profile"))
                                .foregroundStyle(.primary)
                        } trailing: {
                            Picker("", selection: $sourceProfileId) {
                                ForEach(otherProfiles) { p in
                                    Text(p.name).tag(p.id)
                                }
                            }
                            .labelsHidden()
                            .fixedSize()
                        }
                    }

                    ProfileImportChecklistView(model: model, sections: $importSections)

                    Section {
                        EmptyView()
                    } footer: {
                        SectionFooterText(model.tr(
                            "Несовместимые маршруты автоматически адаптируются к режиму («Двойной» / «Только VPS» / «Только VPN») выбранного профиля.",
                            "Incompatible routes automatically adapt to the target profile mode (Dual / VPS Only / VPN Only)."
                        ))
                    }
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .scrollDisabled(true)
            .frame(minHeight: 310)

            Divider()

            HStack(spacing: 10) {
                Spacer()
                Button(model.tr("Отмена", "Cancel")) {
                    isPresented = false
                }
                .keyboardShortcut(.cancelAction)
                .help(model.tr("Отменить импорт настроек (Esc)", "Cancel settings import (Esc)"))

                Button(model.tr("Импортировать", "Import")) {
                    let dstId = store.config.selectedProfileId
                    store.importProfileSettings(from: sourceProfileId, to: dstId, sections: importSections)
                    if dstId == store.config.activeProfileId {
                        model.syncActiveProfileTogglesFromConfig()
                        model.autoApplyConfigToCore(reason: model.tr("Параметры импортированы и применены", "Settings imported and applied"))
                    } else if store.config.hasConfiguredVps {
                        vps.pushSubgenStateToVPS(configStore: store, appState: nil)
                        model.showToast(model.tr("Параметры импортированы в профиль", "Settings imported into profile"))
                    } else {
                        model.showToast(model.tr("Параметры импортированы в профиль", "Settings imported into profile"))
                    }
                    isPresented = false
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(otherProfiles.isEmpty || (!importSections.directionsAndForbidDirect && !importSections.defaults && !importSections.games && !importSections.rules && !importSections.resilienceAndLan))
                .help(model.tr("Перенести отмеченные разделы в открытый профиль", "Import checked sections into the selected profile"))
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
        .buttonBorderShape(.capsule)
        .frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear {
            if let first = otherProfiles.first {
                sourceProfileId = first.id
            }
        }
    }
}

struct ProfileModalOverlayContent: View {
    @Binding var showCreate: Bool
    @Binding var showImport: Bool
    @ObservedObject var model: AppState
    @ObservedObject var store: ConfigStore
    @ObservedObject var vps: VPSMonitor
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            Color.black.opacity(colorScheme == .dark ? 0.48 : 0.26)
                .contentShape(Rectangle())
                .onTapGesture {
                    showCreate = false
                    showImport = false
                }
            Group {
                if showCreate {
                    ProfileCreateSheetView(model: model, store: store, vps: vps, isPresented: $showCreate)
                } else {
                    ProfileImportSheetView(model: model, store: store, vps: vps, isPresented: $showImport)
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color(nsColor: .windowBackgroundColor))
            )
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor).opacity(0.45), lineWidth: 0.6)
            )
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.45 : 0.20), radius: 26, x: 0, y: 12)
            .onTapGesture {}
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Profile Parameters View (`Параметры`)
struct ProfileParametersView: View {
    @ObservedObject var model: AppState
    @ObservedObject var store: ConfigStore
    @ObservedObject var vps: VPSMonitor
    @ObservedObject var holder: MainNavHolder

    @State private var nameDraft: String = ""
    @FocusState private var nameFieldFocused: Bool

    private var profIdx: Int? {
        store.config.profiles.firstIndex(where: { $0.id == store.config.selectedProfileId })
    }

    private var prof: RoutingProfile {
        store.config.selectedProfile
    }

    private var isEditingActive: Bool {
        store.config.selectedProfileId == store.config.activeProfileId
    }

    private func mutateProfile(_ block: (inout RoutingProfile) -> Void) {
        guard let idx = profIdx else { return }
        block(&store.config.profiles[idx])
        store.save()
        if isEditingActive {
            model.syncActiveProfileTogglesFromConfig()
            model.autoApplyConfigToCore()
        } else if store.config.hasConfiguredVps {
            vps.pushSubgenStateToVPS(configStore: store, appState: nil)
        }
    }

    var body: some View {
        let availModes = store.config.availableRoutingModes(for: prof.id)
        let effMode = store.config.effectiveRoutingMode(for: prof.routingMode, profileId: prof.id)

        Form {
            if !isEditingActive {
                Section {
                    CardRow {
                        StatusRowLabel(
                            title: model.tr("Редактируется неактивный профиль («\(prof.name)»)", "Editing Inactive Profile (“\(prof.name)”)"),
                            subtitle: model.tr(
                                "Туннель на Mac продолжает работать по активному профилю «\(store.config.activeProfile.name)». Нажми справа, чтобы переключить Mac на «\(prof.name)».",
                                "Your Mac keeps running on “\(store.config.activeProfile.name)”. Click Activate to switch your Mac onto “\(prof.name)”."
                            ),
                            statusIcon: "info.circle.fill",
                            statusIconColor: Color.accentColor
                        )
                    } trailing: {
                        Button(model.tr("Сделать активным", "Activate")) {
                            model.switchActiveProfile(prof.id)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            }

            Section {
                CardRow {
                    Text(model.tr("Название профиля", "Profile Name"))
                } trailing: {
                    TextField("", text: $nameDraft)
                        .textFieldStyle(.plain)
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        .focused($nameFieldFocused)
                        .frame(minWidth: 160, maxWidth: 240)
                        .onSubmit { commitNameDraft() }
                        .onChange(of: nameFieldFocused) { _, focused in
                            if !focused { commitNameDraft() }
                        }
                }

                CardRow {
                    StatusRowLabel(
                        title: model.tr("Режим работы", "Operating Mode"),
                        subtitle: availModes.count > 1
                            ? model.tr("Двойная цепочка (VPN → VPS), только твой VPS или только коммерческий VPN.", "Dual Chain (VPN → VPS), Personal VPS Only, or VPN Only.")
                            : model.tr("Подключи VPS или добавь подписку VPN, чтобы разблокировать остальные режимы.", "Connect a VPS or add a VPN subscription to unlock additional modes.")
                    )
                } trailing: {
                    if availModes.count > 1 {
                        Picker("", selection: Binding(
                            get: { store.config.effectiveRoutingMode(for: prof.routingMode, profileId: prof.id) },
                            set: { newMode in
                                mutateProfile { p in
                                    p.routingMode = newMode
                                    let dirs = p.normalizedDirections
                                    var updatedCfg = store.config
                                    if let idx = updatedCfg.profiles.firstIndex(where: { $0.id == p.id }) {
                                        updatedCfg.profiles[idx] = p
                                    }
                                    let profAutoDirs = store.availableAutoDirections(for: p.id, using: updatedCfg, dirsOverride: dirs)
                                    p.defaults.world = updatedCfg.clampedRoute(p.defaults.world, for: newMode, profileId: p.id, availableAutoDirs: profAutoDirs)
                                    p.defaults.ru = updatedCfg.clampedRoute(p.defaults.ru, for: newMode, directionCode: "RU", forbidDirect: dirs.contains("RU") && p.isDirectForbidden(for: "RU"), profileId: p.id, availableAutoDirs: profAutoDirs)
                                    p.defaults.by = updatedCfg.clampedRoute(p.defaults.by, for: newMode, directionCode: "BY", forbidDirect: dirs.contains("BY") && p.isDirectForbidden(for: "BY"), profileId: p.id, availableAutoDirs: profAutoDirs)
                                    p.defaults.az = updatedCfg.clampedRoute(p.defaults.az, for: newMode, directionCode: "AZ", forbidDirect: dirs.contains("AZ") && p.isDirectForbidden(for: "AZ"), profileId: p.id, availableAutoDirs: profAutoDirs)
                                    p.defaults.games = updatedCfg.clampedRoute(p.defaults.games, for: newMode, profileId: p.id, availableAutoDirs: profAutoDirs)
                                    p.defaults.push = updatedCfg.clampedRoute(p.defaults.push, for: newMode, profileId: p.id, availableAutoDirs: profAutoDirs)
                                    let torUsesVpn = newMode.usesVpn && !updatedCfg.activeSubscriptions(for: p.id).isEmpty
                                    let torHasNodes = torUsesVpn && store.hasCachedTorrentNodes(for: p.id, using: updatedCfg)
                                    let torHasProxy = torUsesVpn || (newMode.usesVps && updatedCfg.hasConfiguredVps)
                                    p.defaults.torrents = ConfigStore.clampedTorrentRoute(
                                        p.defaults.torrents,
                                        usesVpn: torUsesVpn,
                                        hasTorrentNodes: torHasNodes,
                                        hasAnyProxy: torHasProxy
                                    )
                                    p.defaults.exceptions = updatedCfg.clampedRoute(p.defaults.exceptions, for: newMode, profileId: p.id, availableAutoDirs: profAutoDirs)
                                }
                            }
                        )) {
                            ForEach(availModes, id: \.self) { m in
                                Text(m.title(model.lang)).tag(m)
                            }
                        }
                        .labelsHidden()
                        .fixedSize()
                    } else {
                        Text((availModes.first ?? effMode).title(model.lang))
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                SectionHeaderText(model.tr("Профиль", "Profile"))
            }

            if effMode.usesVpn && !store.config.subscriptions.isEmpty {
                let globallyEnabledIds = Set(store.config.subscriptions.filter(\.enabled).map(\.id))
                let checkedEnabledIds: Set<UUID> = prof.enabledSubscriptionIds.isEmpty
                    ? globallyEnabledIds
                    : Set(prof.enabledSubscriptionIds).intersection(globallyEnabledIds)
                Section {
                    ForEach(store.config.subscriptions) { sub in
                        let isChecked = prof.enabledSubscriptionIds.isEmpty ? sub.enabled : prof.enabledSubscriptionIds.contains(sub.id)
                        let isLastActive = sub.enabled && isChecked && checkedEnabledIds.count <= 1
                        CardRow {
                            StatusRowLabel(
                                title: sub.name.isEmpty ? "VPN" : sub.name,
                                subtitle: !sub.enabled
                                    ? model.tr("Глобально выключена в разделе «Подписки VPN»", "Globally disabled in VPN Subscriptions")
                                    : (isLastActive
                                        ? model.tr("Единственная активная подписка в профиле (нельзя выключить все)", "Only active subscription in this profile (cannot uncheck all)")
                                        : model.tr("Подписка активна", "Subscription active"))
                            )
                        } trailing: {
                            NativeTahoeSwitch(
                                isOn: Binding(
                                    get: { isChecked },
                                    set: { on in
                                        let allEnabledIds = Set(store.config.subscriptions.filter(\.enabled).map(\.id))
                                        mutateProfile { p in
                                            if p.enabledSubscriptionIds.isEmpty {
                                                p.enabledSubscriptionIds = store.config.subscriptions.filter(\.enabled).map(\.id)
                                            }
                                            if on {
                                                if !p.enabledSubscriptionIds.contains(sub.id) { p.enabledSubscriptionIds.append(sub.id) }
                                            } else {
                                                let remainingEnabled = Set(p.enabledSubscriptionIds).intersection(allEnabledIds).subtracting([sub.id])
                                                guard !remainingEnabled.isEmpty else { return }
                                                p.enabledSubscriptionIds.removeAll { $0 == sub.id }
                                            }
                                            if !allEnabledIds.isEmpty && Set(p.enabledSubscriptionIds).isSuperset(of: allEnabledIds) {
                                                p.enabledSubscriptionIds = []
                                            }
                                        }
                                    }
                                ),
                                disabled: !sub.enabled || isLastActive
                            )
                        }
                    }
                } header: {
                    SectionHeaderText(model.tr("Подключённые подписки VPN", "Linked VPN Subscriptions"))
                } footer: {
                    SectionFooterText(model.tr(
                        "В каждом VPN-профиле должна оставаться минимум одна активная подписка. Если подписка не нужна нигде — выключи её в разделе «Подписки VPN».",
                        "At least one active subscription must stay linked to a VPN profile. To turn off all VPN nodes, disable the subscription globally in VPN Subscriptions."
                    ))
                }
            }

            Section {
                CardRow {
                    HStack(spacing: 10) {
                        Image(systemName: "globe")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 20)
                        StatusRowLabel(
                            title: model.tr("Весь мир", "World"),
                            subtitle: model.tr("Базовый маршрут по умолчанию (всегда включён)", "Base global route (always enabled)")
                        )
                    }
                } trailing: {
                    NativeTahoeSwitch(isOn: .constant(true), disabled: true)
                }

                let dirOptions: [(code: String, label: String)] = [
                    ("RU", model.tr("Россия", "Russia")),
                    ("BY", model.tr("Беларусь", "Belarus")),
                    ("AZ", model.tr("Азербайджан", "Azerbaijan")),
                ]
                ForEach(dirOptions, id: \.code) { item in
                    let isDirOn = prof.isDirectionEnabled(item.code)
                    CardRow {
                        HStack(spacing: 10) {
                            FlagpackIconView(code: item.code)
                                .frame(width: 20)
                            StatusRowLabel(
                                title: "\(item.label) · \(item.code)",
                                subtitle: isDirOn
                                    ? model.tr("Выделена отдельная категория в маршрутах и правилах", "Dedicated country category in Routes and Rules")
                                    : model.tr("Направление отключено (идёт через маршрут «Мир»)", "Disabled (uses World route)")
                            )
                        }
                    } trailing: {
                        NativeTahoeSwitch(
                            isOn: Binding(
                                get: { isDirOn },
                                set: { on in
                                    mutateProfile { p in
                                        var dirs = Set(p.normalizedDirections)
                                        if on { dirs.insert(item.code) } else { dirs.remove(item.code) }
                                        p.enabledDirections = ["RU", "BY", "AZ"].filter { dirs.contains($0) }
                                    }
                                }
                            )
                        )
                    }
                }
            } header: {
                SectionHeaderText(model.tr("Направления маршрутизации", "Routing Directions"))
            }

            if !prof.normalizedDirections.isEmpty {
                Section {
                    let effMode = store.config.effectiveRoutingMode(for: prof.routingMode, profileId: prof.id)
                    let dirLabels: [String: String] = [
                        "RU": model.tr("Россия", "Russia"),
                        "BY": model.tr("Беларусь", "Belarus"),
                        "AZ": model.tr("Азербайджан", "Azerbaijan"),
                    ]
                    ForEach(prof.normalizedDirections, id: \.self) { code in
                        let label = dirLabels[code] ?? code
                        let forbid = prof.isDirectForbidden(for: code)
                        CardRow {
                            HStack(spacing: 10) {
                                FlagpackIconView(code: code)
                                    .frame(width: 20)
                                StatusRowLabel(
                                    title: model.tr("Запретить DIRECT · \(label)", "Forbid DIRECT · \(label)"),
                                    subtitle: forbid
                                        ? model.tr("DIRECT скрыт: трафик этой страны идёт строго через VPN или VPS", "DIRECT hidden: country traffic stays encrypted via VPN or VPS")
                                        : model.tr("Прямой выход (DIRECT) разрешён в списке маршрутов", "Direct bypass (DIRECT) is allowed in route options")
                                )
                            }
                        } trailing: {
                            NativeTahoeSwitch(
                                isOn: Binding(
                                    get: { forbid },
                                    set: { newVal in
                                        let catTag = ConfigStore.categoryTag(forDirection: code)
                                        let curRoute = catTag.map { prof.defaults.route(for: $0) } ?? ""
                                        if !newVal {
                                            let ok = confirmDialog(
                                                title: model.tr("Разрешить прямой выход (DIRECT) для \(code)?", "Allow DIRECT bypass for \(code)?"),
                                                message: model.tr(
                                                    "Сайты и банки этой страны получат возможность выходить напрямую через текущего провайдера (минуя VPN/VPS).",
                                                    "Websites and banks in \(code) may route directly via your local ISP outside any VPN/VPS."
                                                ),
                                                confirmTitle: model.tr("Разрешить DIRECT", "Allow DIRECT"),
                                                cancelTitle: model.tr("Оставить запрет", "Keep Forbidden"),
                                                destructive: true
                                            )
                                            if !ok { return }
                                        } else if curRoute == "DIRECT" {
                                            let nextRoute = store.config.clampedRoute("DIRECT", for: effMode, directionCode: code, forbidDirect: true, profileId: prof.id)
                                            let ok = confirmDialog(
                                                title: model.tr("Запретить DIRECT для \(code)?", "Forbid DIRECT for \(code)?"),
                                                message: model.tr(
                                                    "Сейчас для \(code) выбран прямой выход DIRECT. При включении защиты маршрут автоматически переключится на «\(model.localizedGroupName(nextRoute))».",
                                                    "Currently \(code) routes via DIRECT. Enabling protection switches it to “\(model.localizedGroupName(nextRoute))”."
                                                ),
                                                confirmTitle: model.tr("Включить защиту", "Enable Lock"),
                                                cancelTitle: model.tr("Отмена", "Cancel"),
                                                destructive: false
                                            )
                                            if !ok { return }
                                        }
                                        mutateProfile { p in
                                            p.forbidDirectByDirection[code] = newVal
                                            if newVal, let tag = catTag {
                                                let cur = p.defaults.route(for: tag)
                                                if cur == "DIRECT" {
                                                    let m = store.config.effectiveRoutingMode(for: p.routingMode, profileId: p.id)
                                                    let next = store.config.clampedRoute(cur, for: m, directionCode: code, forbidDirect: true, profileId: p.id)
                                                    p.defaults.setRoute(next, for: tag)
                                                }
                                            }
                                        }
                                    }
                                )
                            )
                        }
                    }
                } header: {
                    SectionHeaderText(model.tr("Защита направлений от прямого выхода (DIRECT)", "Direct-IP Leak Protection (Forbid DIRECT)"))
                }
            }

            Section {
                CardRow {
                    StatusRowLabel(
                        title: model.tr("Автолечение и возврат маршрутов", "Auto-Heal & Route Recovery"),
                        subtitle: effMode == .vpnOnly
                            ? model.tr(
                                "Автоматически переключает на рабочий сервер подписки при зависании или сбое текущего узла.",
                                "Automatically switches to a working subscription server if the current node stalls or fails."
                            )
                            : (effMode == .vpsOnly
                                ? model.tr(
                                    "Автоматически переключает транспорт твоего VPS \(model.vpsCountryCode) (Vision ↔ Hysteria2) при сбое основного канала.",
                                    "Automatically switches your VPS \(model.vpsCountryCode) transport (Vision ↔ Hysteria2) if the primary link stalls."
                                )
                                : model.tr(
                                    "Меняет зависший транзитный сервер внутри связки «VPN → VPS \(model.vpsCountryCode)» без смены твоего выходного IP \(model.vpsCountryCode).",
                                    "Rotates broken transit nodes inside “VPN → VPS \(model.vpsCountryCode)” while keeping your \(model.vpsCountryCode) exit IP unchanged."
                                ))
                    )
                } trailing: {
                    NativeTahoeSwitch(
                        isOn: Binding(get: { prof.autoFallback }, set: { v in mutateProfile { $0.autoFallback = v } })
                    )
                }

                if effMode == .dual {
                    CardRow {
                        StatusRowLabel(
                            title: model.tr("Прямой резерв через свой VPS при сбое подписки", "Direct VPS Fallback When Subscription Fails"),
                            subtitle: model.tr(
                                "Если недоступны все транзитные узлы подписки, временно переводит связку на прямой канал твоего VPS \(model.vpsCountryCode).",
                                "Temporarily falls back to direct VPS \(model.vpsCountryCode) if all transit subscription nodes fail."
                            )
                        )
                    } trailing: {
                        NativeTahoeSwitch(
                            isOn: Binding(get: { prof.vpnFallbackToVps }, set: { v in mutateProfile { $0.vpnFallbackToVps = v } }),
                            disabled: !prof.autoFallback
                        )
                    }
                }

                if effMode.usesVps {
                    CardRow {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(model.tr("Жёсткая защита IP моего VPS · антифрод", "Strict VPS IP Lock · Anti-Fraud"))
                                    .font(.body)
                                PeelInfoButton(
                                    title: model.tr("Антифрод-защита IP твоего VPS", "Strict VPS IP Lock · Anti-Fraud"),
                                    message: model.tr(
                                        "Когда включено (рекомендуется): при сбое VPS (\(model.vpsCountryCode)) трафик категорий на VPS останавливается, чтобы сервисы с проверкой региона и сессии (стриминг, банки, облачные и ИИ‑подписки, рабочие аккаунты) не заметили внезапной смены страны и IP.\n\nКогда выключено: при падении VPS трафик временно переводится на общие узлы коммерческого VPN (без твоего VPS) и автоматически вернётся обратно, как только VPS восстановится.",
                                        "When ON (recommended): if your VPS (\(model.vpsCountryCode)) goes down, traffic pinned to it stops instead of switching countries — protecting region-sensitive services, streaming, online banking, and AI/cloud accounts.\n\nWhen OFF: traffic temporarily fails over to shared commercial VPN nodes without your VPS and auto-restores once VPS recovers."
                                    )
                                )
                            }
                            Text(model.tr(
                                "Блокирует откат на общий VPN‑IP при сбое VPS — защищает чувствительные к смене страны подписки, стриминг, банки и рабочие аккаунты.",
                                "Blocks failover onto shared VPN IPs if VPS fails — protecting region-sensitive subscriptions, streaming, banks, and work accounts."
                            ))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        }
                    } trailing: {
                        NativeTahoeSwitch(
                            isOn: Binding(
                                get: { prof.strictVpsIpLock },
                                set: { next in
                                    if !next {
                                        let ok = confirmDialog(
                                            title: model.tr("Отключить антифрод-защиту IP VPS?", "Disable Strict VPS IP Lock?"),
                                            message: model.tr(
                                                "Если твой VPS перестанет отвечать, трафик пойдёт через общие серверы подписки. Сервисы с проверкой региона (стриминг, банки, облачные и ИИ‑подписки) могут заблокировать сессию или потребовать проверку из‑за резкой смены страны и IP.\n\nКогда VPS вернётся в сеть, трафик переключится обратно сам.",
                                                "If your VPS becomes unreachable, routes will temporarily use shared commercial VPN IPs. Region-sensitive services (streaming, banks, AI/cloud subscriptions) may flag sessions on sudden country jumps.\n\nTraffic will automatically return once your VPS recovers."
                                            ),
                                            confirmTitle: model.tr("Отключить защиту", "Disable Lock"),
                                            cancelTitle: model.tr("Оставить включённой", "Keep Enabled"),
                                            destructive: true
                                        )
                                        if !ok { return }
                                    }
                                    mutateProfile { $0.strictVpsIpLock = next }
                                }
                            )
                        )
                    }
                }

                CardRow {
                    StatusRowLabel(
                        title: model.tr("Обход локальной сети · LAN, AirDrop и принтеры", "Local Network Bypass · LAN, AirDrop & Printers"),
                        subtitle: model.tr("Пускает домашние устройства, NAS, AirDrop и localhost мимо туннеля.", "Routes home devices, NAS, AirDrop, and localhost directly outside the tunnel.")
                    )
                } trailing: {
                    NativeTahoeSwitch(
                        isOn: Binding(get: { prof.lanBypass }, set: { v in mutateProfile { $0.lanBypass = v } })
                    )
                }
            } header: {
                SectionHeaderText(model.tr("Отказоустойчивость, антифрод и LAN", "Failover, Anti-Fraud & LAN"))
            }

            Section {
                CardRow {
                    StatusRowLabel(
                        title: model.tr("Импортировать настройки из другого профиля", "Import Settings from Another Profile"),
                        subtitle: model.tr("Перенести маршруты, направления, игры или правила с выбором разделов.", "Copy routes, directions, games, or rules selectively.")
                    )
                } trailing: {
                    Button(model.tr("Импортировать", "Import")) {
                        if store.config.requireBiometricAuth && !model.authLock.isUnlocked {
                            model.authLock.verifyOwnerOnce(
                                reason: model.tr("Подтверди Touch ID или пароль Mac для импорта профиля", "Authenticate with Touch ID or Mac password to import a profile")
                            ) { ok in
                                if ok { holder.showImportProfileSheet = true }
                            }
                        } else {
                            holder.showImportProfileSheet = true
                        }
                    }
                    .fixedSize()
                    .disabled(store.config.profiles.count < 2)
                }

                CardRow {
                    StatusRowLabel(
                        title: model.tr("Удалить этот профиль", "Delete This Profile"),
                        subtitle: store.config.profiles.count <= 1
                            ? model.tr("В системе всегда должен оставаться минимум один профиль.", "At least one profile must remain configured.")
                            : model.tr("Удалит профиль и отзовёт его удалённый токен подписки на VPS.", "Deletes this profile and revokes its remote subscription token on VPS.")
                    )
                } trailing: {
                    Button(model.tr("Удалить", "Delete"), role: .destructive) {
                        let ok = confirmDialog(
                            title: model.tr("Удалить профиль «\(prof.name)»?", "Delete Profile “\(prof.name)” ?"),
                            message: model.tr("Его правила и мобильная QR-ссылка будут удалены и отозваны с VPS.", "Its rules and remote mobile link will be removed and revoked on VPS."),
                            confirmTitle: model.tr("Удалить", "Delete"),
                            cancelTitle: model.tr("Отмена", "Cancel"),
                            destructive: true
                        )
                        if ok {
                            let wasActive = (prof.id == store.config.activeProfileId)
                            let oldTok = prof.remoteSubToken
                            _ = store.deleteProfile(id: prof.id)
                            let hasVpsTokenToDelete = !oldTok.isEmpty && store.config.hasConfiguredVps
                            if wasActive {
                                model.resetStaleFallbackState()
                                model.syncActiveProfileTogglesFromConfig()
                                model.autoApplyConfigToCore(skipVpsSync: hasVpsTokenToDelete) {
                                    if hasVpsTokenToDelete {
                                        vps.deleteStaleProfileTokens([oldTok], configStore: store)
                                    }
                                }
                            } else if hasVpsTokenToDelete {
                                vps.deleteStaleProfileTokens([oldTok], configStore: store)
                            } else if store.config.hasConfiguredVps {
                                vps.pushSubgenStateToVPS(configStore: store, appState: nil)
                            }
                        }
                    }
                    .disabled(store.config.profiles.count <= 1 || model.isEngineLocked || vps.isSyncingRemoteSub)
                }
            } header: {
                SectionHeaderText(model.tr("Управление профилем", "Profile Management"))
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .onAppear { nameDraft = prof.name }
        .onChange(of: store.config.selectedProfileId) { _, _ in nameDraft = store.config.selectedProfile.name }
        .onChange(of: store.config.selectedProfile.name) { _, newName in
            if !nameFieldFocused && nameDraft != newName {
                nameDraft = newName
            }
        }
    }

    private func commitNameDraft() {
        let trimmed = nameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != prof.name else {
            if trimmed.isEmpty { nameDraft = prof.name }
            return
        }
        mutateProfile { $0.name = trimmed }
    }
}

// MARK: - VPN Subscriptions View & Modal (`Подписки VPN`)
struct SubscriptionModalSheetView: View {
    @ObservedObject var model: AppState
    @ObservedObject var store: ConfigStore
    @ObservedObject var holder: MainNavHolder

    @State private var nameDraft: String = ""
    @State private var urlDraft: String = ""
    @State private var isTestingBeforeSave: Bool = false
    @State private var testErrorMsg: String = ""
    @State private var sessionId: UUID = UUID()
    @FocusState private var urlFocused: Bool

    private var editingEntry: VPNSubscriptionEntry? {
        holder.editingSubscription
    }

    private var cleanUrl: String {
        urlDraft.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSave: Bool {
        ShytokrytoConfig.isValidHttpUrl(cleanUrl)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(editingEntry == nil
                    ? model.tr("Новая подписка VPN", "New VPN Subscription")
                    : model.tr("Редактировать подписку", "Edit VPN Subscription")
                )
                .font(.title3.weight(.semibold))
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 8)

            Form {
                Section {
                    CardRow {
                        Text(model.tr("Название", "Provider Name"))
                            .foregroundStyle(.primary)
                    } trailing: {
                        TextField("", text: $nameDraft, prompt: Text(model.tr("Опционально · автоопределение", "Optional · auto-detected")))
                            .textFieldStyle(.plain)
                            .labelsHidden()
                            .multilineTextAlignment(.trailing)
                            .padding(.leading, 8)
                            .padding(.vertical, 4)
                            .frame(minWidth: 200, maxWidth: 290)
                    }

                    CardRow {
                        Text(model.tr("Ссылка подписки", "Subscription URL"))
                            .foregroundStyle(.primary)
                    } trailing: {
                        TextField("", text: $urlDraft, prompt: Text("https://..."))
                            .textFieldStyle(.plain)
                            .labelsHidden()
                            .multilineTextAlignment(.trailing)
                            .font(.callout.monospaced())
                            .focused($urlFocused)
                            .padding(.leading, 8)
                            .padding(.vertical, 4)
                            .frame(minWidth: 220, maxWidth: 320)
                            .onChange(of: urlDraft) { _, _ in
                                if !testErrorMsg.isEmpty { testErrorMsg = "" }
                            }
                    }

                    if isTestingBeforeSave {
                        CardRow {
                            HStack(spacing: 8) {
                                SmallSpinnerView()
                                Text(model.tr("Проверяю ссылку и список серверов…", "Verifying URL and server list…"))
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    } else if !testErrorMsg.isEmpty {
                        CardRow {
                            StatusRowLabel(
                                title: model.tr("Проверка подписки не пройдена", "Subscription check failed"),
                                subtitle: testErrorMsg,
                                statusIcon: "xmark.circle.fill",
                                statusIconColor: StatusPalette.red
                            )
                        }
                    }
                } footer: {
                    SectionFooterText(model.tr(
                        "Поддерживаются Clash/Mihomo YAML и списки (12 протоколов: VLESS/XHTTP, Trojan, Hysteria2, TUIC, Shadowsocks, VMess, AnyTLS, WireGuard/AmneziaWG, SOCKS5, HTTP(S), ShadowTLS и Mieru). Критерии выбора описаны в Справке.",
                        "Supports Clash/Mihomo YAML and URI lists (12 protocols: VLESS/XHTTP, Trojan, Hysteria2, TUIC, Shadowsocks, VMess, AnyTLS, WireGuard/AmneziaWG, SOCKS5, HTTP(S), ShadowTLS, and Mieru). See Help guides for provider criteria."
                    ))
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .scrollDisabled(true)
            .frame(minHeight: (isTestingBeforeSave || !testErrorMsg.isEmpty) ? 215 : 155)

            Divider()

            HStack(spacing: 10) {
                Spacer()

                Button(model.tr("Отмена", "Cancel")) {
                    holder.showSubscriptionSheet = false
                }
                .keyboardShortcut(.cancelAction)
                .help(model.tr("Закрыть без сохранения (Esc)", "Close without saving (Esc)"))

                Button {
                    guard canSave, !isTestingBeforeSave else { return }
                    testErrorMsg = ""
                    let host = URL(string: cleanUrl)?.host ?? "VPN"
                    let cleanName = nameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                    let finalName = cleanName.isEmpty ? ShytokrytoConfig.friendlySubName(fromHost: host) : cleanName

                    let isEditing = editingEntry != nil
                    let candidateId = editingEntry?.id ?? UUID()
                    let candidate = VPNSubscriptionEntry(
                        id: candidateId,
                        name: finalName,
                        url: cleanUrl,
                        enabled: editingEntry?.enabled ?? true
                    )
                    isTestingBeforeSave = true
                    let activeSession = sessionId
                    model.testSubscriptionEntry(candidate, saveOnSuccess: false) { ok in
                        guard sessionId == activeSession && holder.showSubscriptionSheet else { return }
                        isTestingBeforeSave = false
                        guard ok else {
                            if !isEditing {
                                model.subTestResultsById.removeValue(forKey: candidateId)
                            }
                            let statusErr = model.subTestStatus.trimmingCharacters(in: .whitespacesAndNewlines)
                            testErrorMsg = statusErr.isEmpty
                                ? model.tr("Не удалось загрузить узлы по этой ссылке — проверь URL", "Failed to load nodes from this subscription URL — check the link")
                                : statusErr
                            return
                        }
                        if let cur = editingEntry, let idx = store.config.subscriptions.firstIndex(where: { $0.id == cur.id }) {
                            store.config.subscriptions[idx].name = finalName
                            store.config.subscriptions[idx].url = cleanUrl
                        } else {
                            let prevEnabled = Set(store.config.subscriptions.filter(\.enabled).map(\.id))
                            store.config.subscriptions.append(candidate)
                            store.includeNewSubscriptionInUnrestrictedProfiles(newSubId: candidate.id, previousEnabledIds: prevEnabled)
                        }
                        store.save()
                        _ = store.reconcileRoutingMode()
                        model.autoApplyConfigToCore(
                            reason: isEditing
                                ? model.tr("Подписка обновлена и применена", "Subscription updated and applied")
                                : model.tr("Подписка добавлена и применена", "Subscription added and applied"),
                            refreshSubscription: true
                        )
                        holder.showSubscriptionSheet = false
                    }
                } label: {
                    HStack(spacing: 6) {
                        if isTestingBeforeSave { SmallSpinnerView() }
                        Text(editingEntry == nil ? model.tr("Добавить", "Add") : model.tr("Сохранить", "Save"))
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave || isTestingBeforeSave)
                .help(editingEntry == nil
                    ? model.tr("Проверить узлы, добавить подписку и применить", "Verify nodes, add subscription, and apply")
                    : model.tr("Проверить изменения, сохранить и применить", "Verify changes, save, and apply"))
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
        .buttonBorderShape(.capsule)
        .frame(width: 500)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear {
            sessionId = UUID()
            isTestingBeforeSave = false
            testErrorMsg = ""
            if let cur = editingEntry {
                nameDraft = cur.name
                urlDraft = cur.url
            } else {
                nameDraft = ""
                urlDraft = ""
            }
            DispatchQueue.main.async {
                urlFocused = true
            }
        }
    }
}

struct SubscriptionModalOverlayContent: View {
    @ObservedObject var model: AppState
    @ObservedObject var store: ConfigStore
    @ObservedObject var holder: MainNavHolder
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            Color.black.opacity(colorScheme == .dark ? 0.48 : 0.26)
                .contentShape(Rectangle())
                .onTapGesture {
                    holder.showSubscriptionSheet = false
                }
            SubscriptionModalSheetView(model: model, store: store, holder: holder)
                .id(holder.editingSubscription?.id.uuidString ?? "new")
                .background(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Color(nsColor: .windowBackgroundColor))
                )
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color(nsColor: .separatorColor).opacity(0.45), lineWidth: 0.6)
                )
                .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.45 : 0.20), radius: 26, x: 0, y: 12)
                .onTapGesture {}
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct SubscriptionsUnifiedView: View {
    @ObservedObject var model: AppState
    @ObservedObject var store: ConfigStore
    @ObservedObject var holder: MainNavHolder

    private func formatBytes(_ b: Int64) -> String {
        guard b > 0 else { return "0 GB" }
        let gb = Double(b) / 1_073_741_824.0
        return gb >= 100 ? String(format: "%.0f GB", gb) : String(format: "%.1f GB", gb)
    }

    private func subIconInfo(sub: VPNSubscriptionEntry, st: ProviderSubStatus?, tst: SubscriptionTestResult?) -> (name: String, color: Color) {
        if !sub.enabled { return ("pause.circle.fill", .secondary) }
        if let ok = tst?.ok {
            return ok
                ? (tst?.warn == true ? ("exclamationmark.triangle.fill", StatusPalette.amber) : ("checkmark.circle.fill", StatusPalette.green))
                : ("xmark.circle.fill", StatusPalette.red)
        }
        if let s = st {
            if !s.ok && s.nodeCount == 0 { return ("xmark.circle.fill", StatusPalette.red) }
            if s.usedCacheFallback { return ("exclamationmark.triangle.fill", StatusPalette.amber) }
            if s.nodeCount > 0 { return ("checkmark.circle.fill", StatusPalette.green) }
        }
        return ("circle", .secondary)
    }

    private func summaryStatusTitle(sub: VPNSubscriptionEntry, st: ProviderSubStatus?, tst: SubscriptionTestResult?) -> String {
        if !sub.enabled {
            return model.tr("Подписка отключена", "Subscription disabled")
        }
        if let err = st?.error, !err.isEmpty, st?.usedCacheFallback != true, (tst?.nodeCount ?? st?.nodeCount ?? 0) == 0 {
            return model.tr("Ошибка обновления", "Update failed")
        }
        let cnt = tst?.nodeCount ?? st?.nodeCount ?? 0
        if cnt > 0 {
            if st?.usedCacheFallback == true {
                return model.tr("Работает из кэша · \(cnt) серв.", "Using cache · \(cnt) nodes")
            }
            return model.tr("Активна · \(cnt) серв.", "Healthy · \(cnt) nodes")
        }
        if let s = tst?.status, !s.isEmpty {
            return s
        }
        return model.tr("Ожидает синхронизации", "Awaiting sync")
    }

    private func summaryWarnReason(sub: VPNSubscriptionEntry, st: ProviderSubStatus?, tst: SubscriptionTestResult?) -> String? {
        guard sub.enabled else { return nil }
        if tst?.warn == true, let s = tst?.status, !s.isEmpty {
            return s
        }
        if st?.usedCacheFallback == true {
            return model.tr("Последнее обновление не удалось · показаны серверы из локального кэша", "Latest refresh failed · using cached server list")
        }
        return nil
    }

    private func summarySyncSubtitle(sub: VPNSubscriptionEntry, st: ProviderSubStatus?, tst: SubscriptionTestResult?) -> String {
        if !sub.enabled {
            return model.tr("Серверы этой подписки не участвуют в пулах", "Nodes from this provider are excluded from pools")
        }
        if let err = st?.error, !err.isEmpty, st?.usedCacheFallback != true, (tst?.nodeCount ?? st?.nodeCount ?? 0) == 0 {
            return err
        }
        let warn = summaryWarnReason(sub: sub, st: st, tst: tst)
        let skipped = st?.skippedNodes ?? 0
        let skipHint = skipped > 0 ? model.tr(" · пропущено \(skipped)", " · \(skipped) skipped") : ""
        let syncTs = st?.lastLiveSuccessAt ?? 0
        if syncTs > 0, let d = model.formatShortDate(Date(timeIntervalSince1970: syncTs)) {
            if let warn {
                return model.tr("Обновлено: \(d)\(skipHint) · \(warn)", "Synced: \(d)\(skipHint) · \(warn)")
            }
            return model.tr("Обновлено: \(d)\(skipHint)", "Synced: \(d)\(skipHint)")
        }
        if let warn { return warn }
        return model.tr("Нажми ↻ или «Обновить все» для загрузки серверов", "Click ↻ or Refresh All to load server nodes")
    }

    var body: some View {
        if store.config.subscriptions.isEmpty {
            CenteredEmptyState(
                systemImage: "globe.badge.chevron.backward",
                title: model.tr("Подписки VPN не добавлены", "No VPN Subscriptions Added"),
                subtitle: model.tr(
                    "Добавь одну или несколько подписок Clash/Mihomo YAML, sing-box JSON, Xray или списки URI (12 протоколов) — серверы объединятся без дублей.",
                    "Add one or more Clash/Mihomo YAML, sing-box JSON, Xray, or URI subscriptions (12 protocols) to merge servers without duplicates."
                )
            ) {
                Button(action: { holder.openNewSubscriptionModal() }) {
                    Text(model.tr("Добавить подписку", "Add Subscription"))
                        .padding(.horizontal, 8)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .help(model.tr("Открыть окно добавления новой подписки VPN", "Open dialog to add a new VPN subscription"))
            }
        } else {
            Form {
                ForEach(store.config.subscriptions) { sub in
                    let sid = sub.id.uuidString
                    let st = model.subStatusById[sid]
                    let tst = model.subTestResultsById[sub.id]
                    let isTesting = tst?.running ?? false
                    let iconInfo = subIconInfo(sub: sub, st: st, tst: tst)
                    let host = URL(string: sub.url)?.host ?? "—"
                    let usedB = tst?.usedBytes ?? st?.usedBytes ?? 0
                    let totalB = tst?.totalBytes ?? st?.totalBytes ?? 0
                    let quotaTitle = totalB > 0
                        ? model.tr("Трафик: \(formatBytes(usedB)) / \(formatBytes(totalB))", "Traffic: \(formatBytes(usedB)) / \(formatBytes(totalB))")
                        : model.tr("Трафик: безлимит", "Traffic: Unlimited")
                    let expTs = tst?.expireAt ?? st?.expireAt ?? 0
                    let expirySub = expTs > 0
                        ? model.tr("Срок действия до \(model.formatShortDate(Date(timeIntervalSince1970: expTs)) ?? "—")", "Expires \(model.formatShortDate(Date(timeIntervalSince1970: expTs)) ?? "—")")
                        : model.tr("Срок действия без ограничений", "No expiration date")

                    Section {
                        // Row 1: Status + per-card actions + switch
                        CardRow {
                            HStack(alignment: .center, spacing: 10) {
                                if isTesting {
                                    SmallSpinnerView(size: 14, controlSize: .small)
                                        .frame(width: 16, height: 16)
                                } else {
                                    Image(systemName: iconInfo.name)
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(iconInfo.color)
                                        .frame(width: 16)
                                        .help(summaryWarnReason(sub: sub, st: st, tst: tst) ?? summaryStatusTitle(sub: sub, st: st, tst: tst))
                                }
                                StatusRowLabel(
                                    title: summaryStatusTitle(sub: sub, st: st, tst: tst),
                                    subtitle: summarySyncSubtitle(sub: sub, st: st, tst: tst)
                                )
                            }
                        } trailing: {
                            HStack(alignment: .center, spacing: 6) {
                                ActionIconButton(
                                    systemImage: "arrow.triangle.2.circlepath",
                                    helpText: model.tr("Проверить и обновить подписку", "Verify and refresh subscription")
                                ) {
                                    if let cur = store.config.subscriptions.first(where: { $0.id == sub.id }) {
                                        model.testSubscriptionEntry(cur, saveOnSuccess: true)
                                    }
                                }
                                .disabled(isTesting)

                                ActionIconButton(
                                    systemImage: "pencil",
                                    helpText: model.tr("Редактировать подписку", "Edit subscription")
                                ) {
                                    holder.openEditSubscriptionModal(sub)
                                }

                                ActionIconButton(
                                    systemImage: "trash",
                                    helpText: model.tr("Удалить подписку", "Remove subscription")
                                ) {
                                    let remainingEnabled = store.config.subscriptions.filter { $0.id != sub.id && $0.enabled }
                                    let solePinned = store.config.profiles.filter { $0.enabledSubscriptionIds == [sub.id] }
                                    let deleteMessage: String
                                    if !solePinned.isEmpty && !remainingEnabled.isEmpty {
                                        let profNames = solePinned.map(\.name).joined(separator: ", ")
                                        let fallbackName = remainingEnabled[0].name.isEmpty ? "VPN" : remainingEnabled[0].name
                                        deleteMessage = model.tr(
                                            "Серверы этого провайдера будут убраны из пула маршрутизации. Профили (\(profNames)) использовали только эту подписку и автоматически переключатся на «\(fallbackName)», чтобы не объединять все остальные подписки.",
                                            "Nodes from this provider will be removed from routing pools. Profiles (\(profNames)) were pinned solely to this subscription and will fall back to “\(fallbackName)” instead of enabling all subscriptions."
                                        )
                                    } else {
                                        deleteMessage = model.tr("Серверы этого провайдера будут убраны из пула маршрутизации.", "Nodes from this provider will be removed from routing pools.")
                                    }
                                    let ok = confirmDialog(
                                        title: model.tr("Удалить подписку «\(sub.name)»?", "Delete Subscription “\(sub.name)” ?"),
                                        message: deleteMessage,
                                        confirmTitle: model.tr("Удалить", "Delete"),
                                        cancelTitle: model.tr("Отмена", "Cancel"),
                                        destructive: true
                                    )
                                    if ok {
                                        DustDisintegrateBurst.triggerAtMouse(in: holder.mainWindow)
                                        withAnimation(.snappy(duration: 0.26)) {
                                            store.config.subscriptions.removeAll { $0.id == sub.id }
                                            let fallbackIds = store.config.subscriptions.first(where: { $0.enabled }).map { [$0.id] } ?? []
                                            for i in store.config.profiles.indices {
                                                let wasSolePinned = store.config.profiles[i].enabledSubscriptionIds == [sub.id]
                                                store.config.profiles[i].enabledSubscriptionIds.removeAll { $0 == sub.id }
                                                if wasSolePinned && !fallbackIds.isEmpty {
                                                    store.config.profiles[i].enabledSubscriptionIds = fallbackIds
                                                }
                                            }
                                            store.save()
                                            _ = store.reconcileRoutingMode()
                                        }
                                        let fm = FileManager.default
                                        let rawSubCache = SecretsVault.supportDirUrl.appendingPathComponent("provider_cache_\(sub.id.uuidString).json")
                                        let lowSubCache = SecretsVault.supportDirUrl.appendingPathComponent("provider_cache_\(sub.id.uuidString.lowercased()).json")
                                        try? fm.removeItem(at: rawSubCache)
                                        try? fm.removeItem(at: lowSubCache)
                                        model.autoApplyConfigToCore()
                                    }
                                }

                                NativeTahoeSwitch(
                                    isOn: Binding(
                                        get: { sub.enabled },
                                        set: { on in
                                            if let i = store.config.subscriptions.firstIndex(where: { $0.id == sub.id }) {
                                                store.config.subscriptions[i].enabled = on
                                                store.save()
                                                _ = store.reconcileRoutingMode()
                                                model.autoApplyConfigToCore(refreshSubscription: on)
                                            }
                                        }
                                    )
                                )
                            }
                        }

                        // Row 2: Masked Endpoint Host + Copy URL
                        CardRow {
                            HStack(alignment: .center, spacing: 10) {
                                Image(systemName: "link")
                                    .font(.system(size: 13.5, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 16)
                                StatusRowLabel(
                                    title: host,
                                    subtitle: model.tr("Ссылка хранится в зашифрованном виде в SecretsVault", "Subscription link encrypted in SecretsVault")
                                )
                            }
                        } trailing: {
                            Button(model.tr("Скопировать URL", "Copy URL")) {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(sub.url, forType: .string)
                                model.showToast(model.tr("Ссылка подписки «\(sub.name)» скопирована", "Subscription URL copied"))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .fixedSize()
                            .help(model.tr("Скопировать ссылку подписки в буфер обмена", "Copy subscription URL to clipboard"))
                        }

                        // Row 3: Traffic Quota + Expiry
                        CardRow {
                            HStack(alignment: .center, spacing: 10) {
                                Image(systemName: "chart.bar.xaxis")
                                    .font(.system(size: 13.5, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 16)
                                StatusRowLabel(
                                    title: quotaTitle,
                                    subtitle: expirySub
                                )
                            }
                        }
                    } header: {
                        HStack(spacing: 8) {
                            SectionHeaderText(sub.name.isEmpty ? "VPN" : sub.name)
                            if !sub.enabled {
                                Text(model.tr("Отключена", "Disabled"))
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 1.5)
                                    .background(Color.primary.opacity(0.06), in: Capsule(style: .continuous))
                            }
                        }
                    }
                    .transition(.blurReplace)
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
        }
    }
}

// MARK: - Headless CLI Modes (`--self-test-ui` & `--mock-screenshots`)
enum ShytokrytoCliModes {
    static func handleIfRequested() {
        let args = CommandLine.arguments

        // Fast headless crypto/vault helpers for Python CLI (`cmd_backup`, zero AppKit initialization)
        if let idx = args.firstIndex(of: "--cli-encrypt-backup"), idx + 2 < args.count {
            let inPath = args[idx + 1]
            let outPath = args[idx + 2]
            let pass = ProcessInfo.processInfo.environment["SHYTOKRYTO_BACKUP_PASS"] ?? ""
            guard !pass.isEmpty,
                  let data = try? Data(contentsOf: URL(fileURLWithPath: inPath)),
                  let enc = SecretsVault.encryptBackup(data: data, password: pass),
                  SecretsVault.writePrivateData(enc, to: URL(fileURLWithPath: outPath), excludeFromBackup: false, secureParentDir: false) else {
                exit(1)
            }
            exit(0)
        }
        if let idx = args.firstIndex(of: "--cli-decrypt-backup"), idx + 2 < args.count {
            let inPath = args[idx + 1]
            let outPath = args[idx + 2]
            let pass = ProcessInfo.processInfo.environment["SHYTOKRYTO_BACKUP_PASS"] ?? ""
            guard !pass.isEmpty,
                  let data = try? Data(contentsOf: URL(fileURLWithPath: inPath)),
                  let plain = SecretsVault.decryptBackup(data: data, password: pass),
                  SecretsVault.writePrivateData(plain, to: URL(fileURLWithPath: outPath), excludeFromBackup: false, secureParentDir: false) else {
                exit(1)
            }
            exit(0)
        }
        if args.contains("--cli-sync-vault") {
            let pullOnly = args.contains("--pull")
            if pullOnly {
                let existing = SecretsVault.loadPayload()
                SecretsVault.savePayload(existing)
                exit(0)
            }
            if let rtData = try? Data(contentsOf: SecretsVault.runtimeSecretsUrl),
               var incoming = try? JSONDecoder().decode(SecretsVault.Payload.self, from: rtData) {
                if incoming.clashApiSecret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let existing = SecretsVault.loadPayload()
                    if !existing.clashApiSecret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        incoming.clashApiSecret = existing.clashApiSecret
                    }
                }
                SecretsVault.savePayload(incoming)
                exit(0)
            }
            exit(1)
        }

        let runSelfTest = args.contains("--self-test-ui")
        let mockDir: String? = {
            guard let idx = args.firstIndex(of: "--mock-screenshots"), idx + 1 < args.count else { return nil }
            return args[idx + 1]
        }()
        guard runSelfTest || mockDir != nil else { return }

        _ = NSApplication.shared
        NSApp.setActivationPolicy(mockDir != nil ? .regular : .prohibited)
        if mockDir != nil {
            NSApp.finishLaunching()
        }

        MainActor.assumeIsolated {
            let state = AppState()
            populateSterileDemoState(state)

            if runSelfTest {
                let docCount = DocsSelfTestRunner.runAllDocsLayoutTests(state: state)
                let holder = MainNavHolder()
                var viewCount = 0
                for sec in AppSection.allCases {
                    holder.section = sec
                    let v = MainAppView(
                        model: state,
                        authLock: state.authLock,
                        configStore: state.configStore,
                        taskRunner: state.taskRunner,
                        vpsMonitor: state.vpsMonitor,
                        appUpdater: state.appUpdater,
                        holder: holder
                    )
                    let host = NSHostingView(rootView: v)
                    for sz in [NSSize(width: 1000, height: 724), NSSize(width: 1280, height: 820)] {
                        host.frame = NSRect(origin: .zero, size: sz)
                        host.layoutSubtreeIfNeeded()
                        _ = host.fittingSize
                    }
                    viewCount += 1
                }
                for obStep in [0, 1] {
                    let ob = OnboardingWelcomeOverlay(
                        model: state,
                        store: state.configStore,
                        vps: state.vpsMonitor,
                        runner: state.taskRunner,
                        initialStep: obStep
                    )
                    let host = NSHostingView(rootView: ob)
                    host.frame = NSRect(origin: .zero, size: NSSize(width: 960, height: 820))
                    host.layoutSubtreeIfNeeded()
                    _ = host.fittingSize
                    viewCount += 1
                }
                // Verify NavigationSplitView preserves the 244pt sidebar column on .docs at 960x820 and 1680x1050
                for sz in [NSSize(width: 960, height: 820), NSSize(width: 1680, height: 1050)] {
                    holder.section = .docs
                    holder.docsSelectedPageId = "01-architecture.md"
                    let testWin = NSWindow(
                        contentRect: NSRect(origin: .zero, size: sz),
                        styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                        backing: .buffered,
                        defer: false
                    )
                    let rootV = MainAppView(
                        model: state,
                        authLock: state.authLock,
                        configStore: state.configStore,
                        taskRunner: state.taskRunner,
                        vpsMonitor: state.vpsMonitor,
                        appUpdater: state.appUpdater,
                        holder: holder
                    )
                    let hv = NSHostingView(rootView: rootV)
                    hv.frame = NSRect(origin: .zero, size: sz)
                    testWin.contentView = hv
                    testWin.layoutIfNeeded()
                    hv.layoutSubtreeIfNeeded()
                    func findSplitViews(_ view: NSView) -> [NSSplitView] {
                        var out: [NSSplitView] = []
                        if let sv = view as? NSSplitView { out.append(sv) }
                        for c in view.subviews { out.append(contentsOf: findSplitViews(c)) }
                        return out
                    }
                    for sv in findSplitViews(hv) where sv.arrangedSubviews.count >= 2 {
                        let firstW = sv.arrangedSubviews[0].frame.width
                        if firstW < 240 {
                            fputs("SELF_TEST_UI_FAIL docs split-view sidebar collapsed to \(firstW) at \(sz)\n", stderr)
                            exit(1)
                        }
                    }
                }
                // Verify every docs anchor resolves uniquely in both RU and EN docs
                let anchorRepo = DocsRepository()
                for docLang in [AppLang.ru, AppLang.en] {
                    anchorRepo.reload(lang: docLang)
                    guard let mobilePage = anchorRepo.pages.first(where: { $0.id == "03-mobile.md" }) else {
                        fputs("SELF_TEST_UI_FAIL missing 03-mobile.md for \(docLang.rawValue)\n", stderr)
                        exit(1)
                    }
                    var resolvedIndices: Set<Int> = []
                    for anc in DocsAnchor.allCases {
                        guard let idx = DocsRepository.resolveAnchorBlockIndex(anchor: anc, markdown: mobilePage.content), idx > 0 else {
                            fputs("SELF_TEST_UI_FAIL unresolved docs anchor \(anc.rawValue) for \(docLang.rawValue)\n", stderr)
                            exit(1)
                        }
                        if !resolvedIndices.insert(idx).inserted {
                            fputs("SELF_TEST_UI_FAIL duplicate docs anchor index \(idx) for \(anc.rawValue) in \(docLang.rawValue)\n", stderr)
                            exit(1)
                        }
                    }
                }
                // Dump generated mihomo YAML (sterile demo state) so the check gate can run `mihomo -t` on it.
                var yamlCount = 0
                if let outDir = ProcessInfo.processInfo.environment["SHYTOKRYTO_SELF_TEST_OUT"], !outDir.isEmpty {
                    state.configStore.save()
                    if !FileManager.default.fileExists(atPath: state.configStore.providerCacheUrl.path) {
                        let mockNodes = """
                        [{"name":"🇩🇪 Германия · Франкфурт","type":"vless","server":"198.51.100.11","port":443,"uuid":"00000000-0000-4000-8000-000000000000"},{"name":"🇷🇺 Россия · Москва","type":"vless","server":"198.51.100.12","port":443,"uuid":"00000000-0000-4000-8000-000000000000"}]
                        """
                        try? mockNodes.write(to: state.configStore.providerCacheUrl, atomically: true, encoding: .utf8)
                    }
                    for prof in state.configStore.config.profiles {
                        for mobile in [false, true] {
                            guard let yaml = state.configStore.generateMihomoYamlViaSubgen(
                                profileId: prof.id,
                                mobile: mobile,
                                offlineCacheOnly: true
                            ) else {
                                fputs("SELF_TEST_UI_FAIL generateMihomoYamlViaSubgen returned nil for profile=\(prof.name) mobile=\(mobile)\n", stderr)
                                exit(1)
                            }
                            let name = "mihomo-\(yamlCount)\(mobile ? "-mobile" : "").yaml"
                            let url = URL(fileURLWithPath: outDir, isDirectory: true).appendingPathComponent(name)
                            if (try? yaml.write(to: url, atomically: true, encoding: .utf8)) != nil { yamlCount += 1 }
                        }
                    }
                }
                let forbiddenUser = "/" + "Users/"
                let forbiddenHome = "/" + "home/"
                let staleSub = "sub " + "toggle"
                let staleDry = "--" + "dry-run"
                for aiLang in [AppLang.ru, AppLang.en] {
                    let promptText = SettingsUnifiedView.loadAIPrompt(lang: aiLang)
                    if promptText.count <= 2000 {
                        fputs("SELF_TEST_UI_FAIL ai-prompt-\(aiLang.rawValue).md failed to load or too short (\(promptText.count))\n", stderr)
                        exit(1)
                    }
                    if promptText.contains(forbiddenUser) || promptText.contains(forbiddenHome)
                        || promptText.contains(staleSub) || promptText.contains(staleDry) {
                        fputs("SELF_TEST_UI_FAIL ai-prompt-\(aiLang.rawValue).md failed privacy or flag check\n", stderr)
                        exit(1)
                    }
                }
                print("SELF_TEST_UI_OK docs=\(docCount) views=\(viewCount) yaml=\(yamlCount)")
                exit(0)
            }

            if let outDir = mockDir {
                NSApp.appearance = NSAppearance(named: .aqua)
                state.authLock.setProtectionEnabled(false)
                state.configStore.config.requireBiometricAuth = false
                state.showOnboardingOverlay = false
                let holder = MainNavHolder()
                let envMap = ProcessInfo.processInfo.environment
                let mockSec = (envMap["SHYTOKRYTO_MOCK_SECTION"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let mockFile = (envMap["SHYTOKRYTO_MOCK_FILENAME"] ?? "readme-screenshot.png").trimmingCharacters(in: .whitespacesAndNewlines)
                let mockScrollFrac = Double(envMap["SHYTOKRYTO_MOCK_SCROLL"] ?? "") ?? 0.0
                let reqHeight = CGFloat(Double(envMap["SHYTOKRYTO_MOCK_HEIGHT"] ?? "") ?? 820.0)
                let maxScrH = NSScreen.main?.visibleFrame.height ?? 1080.0
                let winHeight = max(700.0, min(reqHeight, maxScrH))

                if envMap["SHYTOKRYTO_MOCK_ALWAYS_QR"] == "1" {
                    state.configStore.config.alwaysShowQrCodes = true
                }
                if mockSec == "setup" {
                    holder.section = .setup
                } else if mockSec == "rules" || mockSec == "rules-games" {
                    holder.section = .rules
                    holder.selectedRulesTab = .games
                    if !state.configStore.config.profiles.isEmpty,
                       state.configStore.config.profiles[0].games.count >= 2 {
                        if envMap["SHYTOKRYTO_MOCK_DIRTY_RULES"] == "1" {
                            let prof = state.configStore.config.profiles[0]
                            holder.mutateStagedRules(for: prof) { games, _ in
                                if games.count >= 2 {
                                    games[1].enabled = false
                                }
                            }
                        } else {
                            state.configStore.config.profiles[0].games[1].enabled = false
                        }
                    }
                } else if mockSec == "rules-direct" {
                    holder.section = .rules
                    holder.selectedRulesTab = .direct
                    if !state.configStore.config.profiles.isEmpty {
                        state.configStore.config.profiles[0].rules = [
                            CustomRuleEntry(matchType: "DOMAIN-SUFFIX", value: "example.com", target: "DIRECT", note: "Пример включённого правила", enabled: true),
                            CustomRuleEntry(matchType: "DOMAIN", value: "paused.example.org", target: "DIRECT", note: "Временно отключено тумблером", enabled: false),
                        ]
                    }
                } else if mockSec == "rules-other" {
                    holder.section = .rules
                    holder.selectedRulesTab = .otherRules
                    if !state.configStore.config.profiles.isEmpty {
                        state.configStore.config.profiles[0].rules = [
                            CustomRuleEntry(matchType: "DOMAIN-SUFFIX", value: "example.com", target: "🌍 Мир", note: "Всегда через основной контур", enabled: true),
                            CustomRuleEntry(matchType: "DOMAIN", value: "paused.example.org", target: "🌍 Мир", note: "Отключено тумблером", enabled: false),
                        ]
                    }
                } else if mockSec == "browsers" {
                    holder.section = .browsers
                } else if mockSec == "settings" {
                    holder.section = .settings
                } else {
                    holder.section = .routes
                }

                let winSize = NSSize(width: 1040, height: winHeight)
                let win = NSWindow(
                    contentRect: NSRect(origin: .zero, size: winSize),
                    styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                    backing: .buffered,
                    defer: false
                )
                win.title = "shytokryto"
                win.titlebarAppearsTransparent = false
                win.titlebarSeparatorStyle = .none
                win.toolbarStyle = .unified
                win.isReleasedWhenClosed = false
                holder.mainWindow = win

                let rootView = MainAppView(
                    model: state,
                    authLock: state.authLock,
                    configStore: state.configStore,
                    taskRunner: state.taskRunner,
                    vpsMonitor: state.vpsMonitor,
                    appUpdater: state.appUpdater,
                    holder: holder
                )
                .frame(width: winSize.width, height: winSize.height)
                .environment(\.colorScheme, .light)

                let hv = NSHostingView(rootView: rootView)
                win.contentView = hv
                if let vis = NSScreen.main?.visibleFrame {
                    win.setFrameOrigin(NSPoint(x: round(vis.midX - winSize.width / 2), y: round(vis.midY - winSize.height / 2)))
                } else {
                    win.center()
                }
                win.makeKeyAndOrderFront(nil)
                win.orderFrontRegardless()
                NSRunningApplication.current.activate(options: .activateAllWindows)
                NSApp.activate()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    NSRunningApplication.current.activate(options: .activateAllWindows)
                    NSApp.activate()
                    win.makeKeyAndOrderFront(nil)
                    win.orderFrontRegardless()
                }

                let outUrl = URL(fileURLWithPath: outDir, isDirectory: true).appendingPathComponent(mockFile.isEmpty ? "readme-screenshot.png" : mockFile)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    NSRunningApplication.current.activate(options: .activateAllWindows)
                    NSApp.activate()
                    win.makeKeyAndOrderFront(nil)
                    win.orderFrontRegardless()
                    if mockScrollFrac > 0.001 {
                        func findScrollViews(_ v: NSView) -> [NSScrollView] {
                            var res: [NSScrollView] = []
                            if let sv = v as? NSScrollView { res.append(sv) }
                            for sub in v.subviews { res.append(contentsOf: findScrollViews(sub)) }
                            return res
                        }
                        let svs = findScrollViews(hv).sorted { ($0.documentView?.frame.height ?? 0) > ($1.documentView?.frame.height ?? 0) }
                        if let mainSv = svs.first, let docV = mainSv.documentView {
                            let maxY = max(0, docV.frame.height - mainSv.contentView.bounds.height)
                            let targetY = min(maxY, max(0, maxY * CGFloat(mockScrollFrac)))
                            docV.scroll(NSPoint(x: 0, y: docV.isFlipped ? targetY : (maxY - targetY)))
                            mainSv.reflectScrolledClipView(mainSv.contentView)
                        }
                    }
                    CATransaction.flush()
                    win.displayIfNeeded()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        var captured = false
                        if win.windowNumber > 0 {
                            let p = Process()
                            p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                            p.arguments = ["-x", "-l", "\(win.windowNumber)", outUrl.path]
                            p.standardOutput = FileHandle.nullDevice
                            p.standardError = FileHandle.nullDevice
                            if (try? p.run()) != nil {
                                p.waitUntilExit()
                            }
                            if p.terminationStatus == 0,
                               let sz = (try? FileManager.default.attributesOfItem(atPath: outUrl.path)[.size] as? NSNumber)?.intValue,
                               sz > 4096 {
                                captured = true
                            }
                        }
                        _ = holder
                        _ = win
                        if captured {
                            print("MOCK_SCREENSHOT_OK \(outUrl.path) active=\(NSApp.isActive) key=\(win.isKeyWindow)")
                            exit(0)
                        }
                        fputs("MOCK_SCREENSHOT_ERR screencapture failed for windowNumber=\(win.windowNumber)\n", stderr)
                        exit(1)
                    }
                }
                NSApp.run()
                exit(0)
            }
        }
    }

    @MainActor
    private static func populateSterileDemoState(_ state: AppState) {
        var mainProf = RoutingProfile.makeDefault(name: "Основной", mode: .dual)
        mainProf.enabledDirections = ["RU", "BY", "AZ"]
        mainProf.defaults = DefaultRoutesConfig(
            world: "VPN Авто → VPS",
            ru: "VPN РФ Авто",
            by: "VPN РБ Авто",
            az: "VPS",
            games: "VPN Игры Авто",
            push: "VPN Авто",
            torrents: "VPN Торренты Авто",
            exceptions: "VPN Авто → VPS"
        )
        var familyProf = RoutingProfile.makeDefault(name: "Семья", mode: .vpnOnly)
        familyProf.enabledDirections = ["RU"]

        state.configStore.config.schemaVersion = 2
        state.configStore.config.serverIp = "203.0.113.10"
        state.configStore.config.serverName = "edge.example.com"
        state.configStore.config.vpsCountryCode = "DE"
        state.configStore.config.sshTarget = "root@203.0.113.10"
        state.configStore.config.uuid = "00000000-0000-4000-8000-000000000000"
        state.configStore.config.publicKey = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"
        state.configStore.config.shortId = "abcd1234"
        state.configStore.config.hy2Password = "demo-hy2-pass"
        state.configStore.config.profiles = [mainProf, familyProf]
        state.configStore.config.activeProfileId = mainProf.id
        state.configStore.config.selectedProfileId = mainProf.id
        state.configStore.config.subscriptions = [
            VPNSubscriptionEntry(id: UUID(), name: "Main Provider", url: "https://sub.example.com/v1/demo", enabled: true)
        ]

        state.singBoxInstalled = true
        state.mihomoInstalled = true
        state.clashInstalled = true
        state.coreDaemonInstalled = true
        state.wdInstalled = true
        state.wdArmed = true
        state.wdDisabled = false
        state.wdFrozen = false
        state.luluInstalled = true
        state.luluExtActive = true
        state.luluPaused = false
        state.clashTunName = "utun4"
        state.apiConnected = true
        state.hasPhysicalNetwork = true
        state.externalIp = "203.0.113.10"
        state.lanIp = "192.168.1.42"
        state.subCachedNodeCount = 48
        state.lastPingDate = Date()

        state.webrtcProtectionEnabled = true
        state.detectedBrowsers = [
            DetectedBrowser(
                id: "com.google.Chrome",
                name: "Google Chrome",
                appPath: "/Applications/Google Chrome.app",
                engine: .chromium,
                supportPath: nil,
                tip: "",
                configured: true,
                isDefault: true,
                extStates: ["tz": .installed, "rtc": .installed, "ub": .installed]
            ),
            DetectedBrowser(
                id: "org.mozilla.firefox",
                name: "Firefox",
                appPath: "/Applications/Firefox.app",
                engine: .gecko,
                supportPath: nil,
                tip: "",
                configured: true,
                isDefault: false,
                extStates: ["tz": .installed, "rtc": .installed, "ub": .installed]
            ),
            DetectedBrowser(
                id: "com.apple.Safari",
                name: "Safari",
                appPath: "/Applications/Safari.app",
                engine: .safari,
                supportPath: nil,
                tip: "",
                configured: true,
                isDefault: false,
                extStates: [:]
            ),
        ]

        state.categoryGroups = [
            ProxyGroupItem(id: "🌍 Мир", name: "🌍 Мир", now: "VPN Авто → VPS", all: ["VPN Авто → VPS", "VPN Ручной → VPS", "VPS", "VPS (Hysteria2)", "VPN Авто", "VPN Игры Авто", "VPN РФ Авто", "VPN РБ Авто", "VPN Ручной", "VPN Игры", "VPN РФ", "VPN РБ", "DIRECT"]),
            ProxyGroupItem(id: "🇷🇺 РФ", name: "🇷🇺 РФ", now: "VPN РФ Авто", all: ["VPN РФ Авто", "VPN Авто", "VPN РФ", "VPS"]),
            ProxyGroupItem(id: "🇧🇾 РБ", name: "🇧🇾 РБ", now: "VPN РБ Авто", all: ["VPN РБ Авто", "VPN Авто", "VPN РБ", "VPS"]),
            ProxyGroupItem(id: "🇦🇿 АЗ", name: "🇦🇿 АЗ", now: "VPS", all: ["VPS", "VPS (Hysteria2)", "VPN АЗ"]),
            ProxyGroupItem(id: "🎮 Игры", name: "🎮 Игры", now: "VPN Игры Авто", all: ["VPN Игры Авто", "VPN Игры", "VPN Авто", "DIRECT"]),
            ProxyGroupItem(id: "🔔 Push", name: "🔔 Push", now: "VPN Авто", all: ["VPN Авто", "DIRECT"]),
            ProxyGroupItem(id: "🧲 Торренты", name: "🧲 Торренты", now: "VPN Торренты Авто", all: ["VPN Торренты Авто", "VPN Торренты", "REJECT", "DIRECT"]),
            ProxyGroupItem(id: "⭐ Исключения", name: "⭐ Исключения", now: "VPN Авто → VPS", all: ["VPN Авто → VPS", "VPS", "VPN Авто", "DIRECT"]),
        ]
        state.serverGroups = [
            ProxyGroupItem(id: "VPN Авто (VPS)", name: "VPN Авто (VPS)", now: "🇩🇪 Германия · Франкфурт", all: ["🇩🇪 Германия · Франкфурт", "🇳🇱 Нидерланды · Амстердам"]),
            ProxyGroupItem(id: "VPN Ручной", name: "VPN Ручной", now: "🇩🇪 Германия · Франкфурт", all: ["🇩🇪 Германия · Франкфурт", "🇳🇱 Нидерланды · Амстердам"]),
            ProxyGroupItem(id: "VPN Игры", name: "VPN Игры", now: "🇩🇪 Германия · Франкфурт", all: ["🇩🇪 Германия · Франкфурт", "🇳🇱 Нидерланды · Амстердам"]),
            ProxyGroupItem(id: "VPN Торренты", name: "VPN Торренты", now: "🇮🇹 Италия Torrent", all: ["🇮🇹 Италия Torrent"]),
            ProxyGroupItem(id: "VPN РФ", name: "VPN РФ", now: "🇷🇺 Россия · Москва", all: ["🇷🇺 Россия · Москва", "🇩🇪 Германия · Франкфурт"]),
            ProxyGroupItem(id: "VPN РБ", name: "VPN РБ", now: "🇧🇾 Беларусь · Минск", all: ["🇧🇾 Беларусь · Минск", "🇩🇪 Германия · Франкфурт"]),
        ]
        state.vpsTargets = ["VPN Авто → VPS", "VPN Ручной → VPS", "VPS", "VPS (Hysteria2)"]
        state.groupResolvedNow = [
            "VPN Авто": "🇩🇪 Германия · Франкфурт",
            "VPN Авто (VPS)": "🇩🇪 Германия · Франкфурт",
            "VPN Игры Авто": "🇩🇪 Германия · Франкфурт",
            "VPN Торренты Авто": "🇮🇹 Италия Torrent",
            "VPN РФ Авто": "🇷🇺 Россия · Москва",
            "VPN РБ Авто": "🇧🇾 Беларусь · Минск",
        ]
        state.proxyDelays = [
            "VPS": 38,
            "VPS (Hysteria2)": 41,
            "VPN Авто": 24,
            "VPN Авто (VPS)": 24,
            "VPN Авто → VPS": 118,
            "VPN Ручной → VPS": 118,
            "🇩🇪 Германия · Франкфурт": 24,
            "🇳🇱 Нидерланды · Амстердам": 31,
            "🇮🇹 Италия Torrent": 49,
            "🇷🇺 Россия · Москва": 46,
            "🇧🇾 Беларусь · Минск": 52,
            "DIRECT": 12,
        ]
        state.resetRouteBannerToHidden()
    }
}

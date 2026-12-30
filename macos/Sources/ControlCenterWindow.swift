// Copyright (c) 2026 twelve-months
// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0

import Cocoa
import ServiceManagement
import SwiftUI

// MARK: - Main Unified macOS 26 Tahoe App View (Real NavigationSplitView + List(.sidebar) + Form(.grouped))
struct MainAppView: View {
    @ObservedObject var model: AppState
    @ObservedObject var authLock: AuthLockManager
    @ObservedObject var configStore: ConfigStore
    @ObservedObject var taskRunner: InAppTaskRunner
    @ObservedObject var vpsMonitor: VPSMonitor
    let appUpdater: AppUpdater
    @ObservedObject var holder: MainNavHolder
    @State private var showProfilePopover: Bool = false
    @State private var hoveredProfileId: UUID? = nil
    @Environment(\.controlActiveState) private var controlActiveState
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            if model.showOnboardingOverlay {
                OnboardingWelcomeOverlay(
                    model: model,
                    store: configStore,
                    vps: vpsMonitor,
                    runner: taskRunner
                )
                .quietTitlebarSeparators(section: holder.section)
                .transition(.identity)
            } else {
                NavigationSplitView(columnVisibility: .constant(.all)) {
                    sidebar
                        .fixedSplitViewColumn(width: 244, collapsible: false)
                        .navigationSplitViewColumnWidth(min: 244, ideal: 244, max: 244)
                        .toolbar(removing: .sidebarToggle)
                } detail: {
                    detailView
                        .navigationSplitViewColumnWidth(min: 700, ideal: 736)
                        .softTopScrollEdgeEffect()
                        .navigationTitle(holder.section.title(model.lang))
                        .toolbar { detailToolbar }
                }
                .navigationSplitViewStyle(.balanced)
                .quietTitlebarSeparators(section: holder.section)
                .allowsHitTesting(model.engineLock == nil)
            }

            ToastOverlayView(toastText: model.toastText)
        }
        .animation(nil, value: model.showOnboardingOverlay)
        .buttonBorderShape(.capsule)
        .background(
            WindowModalHost(
                isPresented: holder.showAddRuleSheet,
                resolvedAppearance: model.resolvedNSAppearance,
                onDismiss: { holder.showAddRuleSheet = false },
                onTeardownCleanup: {
                    if holder.editingGame != nil || holder.editingRule != nil {
                        DispatchQueue.main.async {
                            holder.editingGame = nil
                            holder.editingRule = nil
                        }
                    }
                }
            ) {
                AddRuleModalOverlayContent(
                    model: model,
                    store: configStore,
                    holder: holder,
                    activeTab: holder.selectedRulesTab,
                    tabTitle: holder.selectedRulesTab.title(model.lang),
                    isPresented: $holder.showAddRuleSheet
                )
            }
        )
        .background(
            WindowModalHost(
                isPresented: holder.showCreateProfileSheet || holder.showImportProfileSheet,
                resolvedAppearance: model.resolvedNSAppearance,
                onDismiss: {
                    holder.showCreateProfileSheet = false
                    holder.showImportProfileSheet = false
                }
            ) {
                ProfileModalOverlayContent(
                    showCreate: $holder.showCreateProfileSheet,
                    showImport: $holder.showImportProfileSheet,
                    model: model,
                    store: configStore,
                    vps: vpsMonitor
                )
            }
        )
        .background(
            WindowModalHost(
                isPresented: holder.showSubscriptionSheet,
                resolvedAppearance: model.resolvedNSAppearance,
                onDismiss: { holder.showSubscriptionSheet = false },
                onTeardownCleanup: {
                    if holder.editingSubscription != nil {
                        DispatchQueue.main.async {
                            holder.editingSubscription = nil
                        }
                    }
                }
            ) {
                SubscriptionModalOverlayContent(
                    model: model,
                    store: configStore,
                    holder: holder
                )
            }
        )
        .background(WindowEngineLockHost(lock: model.engineLock))
        .onAppear {
            authLock.onDidLock = { [weak holder] in
                holder?.editingGame = nil
                holder?.editingRule = nil
                holder?.editingSubscription = nil
                holder?.showAddRuleSheet = false
                holder?.showCreateProfileSheet = false
                holder?.showImportProfileSheet = false
                holder?.showSubscriptionSheet = false
            }
            model.onReactiveDiagDirty = { [weak taskRunner, weak model] ids in
                taskRunner?.markChecksOk(ids: ids)
                if let m = model, !(taskRunner?.diagItems.isEmpty ?? true) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                        taskRunner?.runDiagnostics(lang: m.lang, silent: true)
                    }
                }
            }
            if !SecretsVault.isCliTestMode && SecretsVault.sandboxRootUrl == nil {
                if configStore.config.hasConfiguredVps {
                    vpsMonitor.detectCountryFromServerIpIfNeeded(configStore: configStore)
                }
                model.activeMainSection = holder.section
                if holder.section == .routes {
                    model.triggerPingOnRoutesOpen()
                }
            } else {
                model.activeMainSection = holder.section
            }
            DispatchQueue.main.async {
                holder.focusMainSidebar()
            }
        }
        .onChange(of: holder.section) { _, newSec in
            model.activeMainSection = newSec
            if newSec == .routes {
                model.triggerPingOnRoutesOpen()
            }
        }
        .onChange(of: configStore.config.profiles.map(\.id)) { _, ids in
            holder.pruneStagedRules(validProfileIds: Set(ids))
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("shytokryto.fullBackupImported"))) { _ in
            holder.stagedRulesByProfile.removeAll()
        }
    }

    private var profileSidebarSections: [AppSection] {
        [.routes, .rules, .setup, .profileParams]
    }

    private var systemSidebarSections: [AppSection] {
        [.subscriptions, .vps, .diagnostics, .browsers, .settings, .docs]
    }

    private var visibleSidebarSections: [AppSection] {
        profileSidebarSections + systemSidebarSections
    }

    private func moveSidebarSelection(delta: Int) {
        let items = visibleSidebarSections
        guard let idx = items.firstIndex(of: holder.section) else { return }
        let next = max(0, min(items.count - 1, idx + delta))
        guard items[next] != holder.section else { return }
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) {
            holder.section = items[next]
        }
    }

    private func shortProfileModeLabel(_ mode: RoutingMode) -> String {
        switch mode {
        case .dual: return "VPN + VPS"
        case .vpsOnly: return model.tr("Только VPS", "VPS Only")
        case .vpnOnly: return model.tr("Только VPN", "VPN Only")
        }
    }

    private var profileSelectorHeader: some View {
        let selected = configStore.config.selectedProfile
        let selectedMode = configStore.config.effectiveRoutingMode(for: selected.routingMode, profileId: selected.id)
        let isEditingActive = (selected.id == configStore.config.activeProfileId)

        return HStack(spacing: 8) {
            Button {
                showProfilePopover.toggle()
            } label: {
                HStack(spacing: 8) {
                    ProfileIdenticonView(seed: selected.id.uuidString, size: 24)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(selected.name)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        HStack(spacing: 5) {
                            Circle()
                                .fill(isEditingActive ? StatusPalette.green : Color.secondary.opacity(0.45))
                                .frame(width: 6, height: 6)
                            Text(shortProfileModeLabel(selectedMode))
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 2)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.leading, 6)
                .padding(.trailing, 10)
                .frame(height: 36)
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(SidebarLiquidGlassButtonStyle(isCircle: false))
            .help(model.tr("Выбрать профиль маршрутизации", "Select routing profile"))
            .popover(isPresented: $showProfilePopover, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.tr("Профили маршрутизации", "Routing Profiles"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.top, 2)
                        .padding(.bottom, 4)

                    ForEach(configStore.config.profiles) { prof in
                        let isAct = (prof.id == configStore.config.activeProfileId)
                        let isSel = (prof.id == configStore.config.selectedProfileId)
                        let effM = configStore.config.effectiveRoutingMode(for: prof.routingMode, profileId: prof.id)
                        Button {
                            configStore.config.selectedProfileId = prof.id
                            configStore.save()
                            showProfilePopover = false
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(Color.accentColor)
                                    .opacity(isSel ? 1 : 0)
                                    .frame(width: 14)
                                ProfileIdenticonView(seed: prof.id.uuidString, size: 18)
                                Text(prof.name)
                                    .font(.body)
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Spacer(minLength: 14)
                                Text(shortProfileModeLabel(effM))
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                Circle()
                                    .fill(isAct ? StatusPalette.green : Color.secondary.opacity(0.32))
                                    .frame(width: 7, height: 7)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(
                                        isSel
                                            ? Color.accentColor.opacity(0.14)
                                            : (hoveredProfileId == prof.id ? Color.primary.opacity(0.07) : Color.clear)
                                    )
                            )
                            .contentShape(Capsule(style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .onHover { hovering in
                            hoveredProfileId = hovering ? prof.id : (hoveredProfileId == prof.id ? nil : hoveredProfileId)
                        }
                    }
                }
                .padding(6)
                .frame(minWidth: 256)
            }

            if !isEditingActive {
                Button {
                    model.switchActiveProfile(selected.id)
                } label: {
                    Image(systemName: "power")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(SidebarLiquidGlassButtonStyle(isCircle: true))
                .help(model.tr("Активировать профиль «\(selected.name)» для Mac", "Activate profile “\(selected.name)” on Mac"))
                .transition(.scale(scale: 0.85).combined(with: .opacity))
            }

            Button {
                let openCreate = {
                    holder.showCreateProfileSheet = true
                }
                if configStore.config.requireBiometricAuth && !authLock.isUnlocked {
                    authLock.verifyOwnerOnce(
                        reason: model.tr("Подтверди Touch ID или пароль Mac для создания профиля", "Authenticate with Touch ID or Mac password to create a profile")
                    ) { ok in
                        if ok { openCreate() }
                    }
                } else {
                    openCreate()
                }
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(SidebarLiquidGlassButtonStyle(isCircle: true))
            .help(model.tr("Создать новый профиль", "Create new profile"))
        }
        .animation(model.isEngineLocked ? nil : .snappy(duration: 0.2), value: isEditingActive)
        .padding(.horizontal, 10)
        .padding(.top, 10)
        .padding(.bottom, 0)
    }

    private func sidebarGroupHeader(_ title: String) -> some View {
        HStack {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.top, 0)
        .padding(.bottom, 6)
    }

    private var sidebar: some View {
        let sidebarSectionGap: CGFloat = 20
        return VStack(spacing: 0) {
            profileSelectorHeader

            VStack(spacing: sidebarSectionGap) {
                VStack(spacing: 2) {
                    sidebarGroupHeader(model.tr("Профиль", "Profile"))
                    ForEach(profileSidebarSections) { sec in
                        sidebarRow(sec)
                    }
                }

                VStack(spacing: 2) {
                    sidebarGroupHeader(model.tr("Система", "System"))
                    ForEach(systemSidebarSections) { sec in
                        sidebarRow(sec)
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 26)

            Spacer(minLength: 0)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture {
                    holder.focusMainSidebar()
                }

            SidebarProtectionTiles(model: model, authLock: authLock)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(SidebarTitlebarWordmarkHost(appearanceMode: model.appearanceMode))
        .background(
            NavResponderAnchor(holder: holder, role: .mainSidebar) { delta in
                moveSidebarSelection(delta: delta)
            }
        )
    }

    private var hasVisibleToolbarButtons: Bool {
        switch holder.section {
        case .routes:
            let selProf = configStore.config.selectedProfile
            let isEditingActive = (selProf.id == configStore.config.activeProfileId)
            let effSelMode = configStore.config.effectiveRoutingMode(for: selProf.routingMode, profileId: selProf.id)
            return (isEditingActive && model.apiConnected)
                || (effSelMode.usesVpn && configStore.config.hasValidVpnUrlFormat(for: selProf.id))
        case .rules:
            return authLock.isUnlocked
        case .setup:
            return false
        case .profileParams:
            return authLock.isUnlocked
        case .subscriptions:
            return authLock.isUnlocked
        case .vps:
            return configStore.config.hasConfiguredVps && authLock.isUnlocked
        case .diagnostics:
            return !taskRunner.diagItems.isEmpty
        case .browsers:
            return model.detectedBrowsers.contains { $0.engine != .safari }
        case .settings:
            return true
        case .docs:
            return holder.docsCurrentScrollOffset > 24
        }
    }

    @ToolbarContentBuilder
    private var detailToolbar: some ToolbarContent {
        if !hasVisibleToolbarButtons {
            if #available(macOS 26.0, *) {
                ToolbarItem(placement: .primaryAction) {
                    Color.clear
                        .frame(width: 1, height: 28)
                        .accessibilityHidden(true)
                }
                .sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: .primaryAction) {
                    Color.clear
                        .frame(width: 1, height: 28)
                        .accessibilityHidden(true)
                }
            }
        }

        if holder.section == .routes {
            let selProfForToolbar = configStore.config.selectedProfile
            let isEditingActiveForToolbar = (selProfForToolbar.id == configStore.config.activeProfileId)
            let effSelModeForToolbar = configStore.config.effectiveRoutingMode(for: selProfForToolbar.routingMode, profileId: selProfForToolbar.id)
            if isEditingActiveForToolbar && model.apiConnected {
                ToolbarItem(placement: .primaryAction) {
                    Button(action: { model.measureDelays() }) {
                        HStack(spacing: 6) {
                            ZStack {
                                if model.isBusy("ping") {
                                    SmallSpinnerView(size: 13, controlSize: .small)
                                } else {
                                    Image(systemName: "waveform.path.ecg")
                                }
                            }
                            .frame(width: 16, height: 16)
                            Text(model.tr("Замерить пинги", "Measure Pings"))
                            if model.autoPingEnabled {
                                HStack(spacing: 4) {
                                    Circle()
                                        .fill(StatusPalette.green)
                                        .frame(width: 6, height: 6)
                                        .accessibilityHidden(true)
                                    Text(model.autoPingIntervalLabel)
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .padding(.horizontal, 6)
                    }
                    .disabled(model.isBusy("ping"))
                    .help(
                        model.autoPingEnabled
                            ? model.tr("Замерить пинги сейчас (автопинг: \(model.autoPingIntervalLabel))", "Measure pings now (auto-ping: \(model.autoPingIntervalLabel))")
                            : model.tr("Замерить пинги маршрутов", "Measure route latencies")
                    )
                }
            }

            if #available(macOS 26.0, *) {
                ToolbarSpacer(.fixed, placement: .primaryAction)
            }

            // Shared glass pill: Refresh + Heal. Labels always stay fixed-frame `Image`
            // (animated via symbolEffect) so macOS 26 never detaches a spinning icon.
            if (effSelModeForToolbar.usesVpn && configStore.config.hasValidVpnUrlFormat(for: selProfForToolbar.id)) || (isEditingActiveForToolbar && model.apiConnected) {
                ToolbarItemGroup(placement: .primaryAction) {
                    if effSelModeForToolbar.usesVpn && configStore.config.hasValidVpnUrlFormat(for: selProfForToolbar.id) {
                        Button(action: { model.refreshAllSubscriptionsNow() }) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .frame(width: 16, height: 16)
                                .symbolEffect(.rotate, options: .repeating, isActive: model.subRefreshRunning)
                                .contentTransition(.identity)
                        }
                        .disabled(model.subRefreshRunning)
                        .help(model.tr("Обновить серверы из подписок VPN", "Refresh servers from VPN subscriptions"))
                        .accessibilityLabel(model.tr("Обновить серверы", "Refresh Servers"))
                    }

                    if isEditingActiveForToolbar && model.apiConnected {
                        Button(action: { model.healNow() }) {
                            Image(systemName: "wrench.and.screwdriver")
                                .frame(width: 16, height: 16)
                                .symbolEffect(.pulse, options: .repeating, isActive: model.isBusy("heal") || model.azHealing)
                                .contentTransition(.identity)
                        }
                        .disabled(!model.hasDetectedRouteIssue || model.isBusy("heal") || model.azHealing)
                        .help(model.tr("Автоматически починить все сбойные маршруты", "Automatically repair all broken routes"))
                        .accessibilityLabel(model.tr("Починить маршруты", "Repair Routes"))
                    }
                }
            }

            if isEditingActiveForToolbar && model.apiConnected && !model.changedRouteCategories.isEmpty {
                if #available(macOS 26.0, *) {
                    ToolbarSpacer(.fixed, placement: .primaryAction)
                }

                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        model.resetRoutesToYamlDefaults()
                    } label: {
                        Image(systemName: "arrow.uturn.backward")
                            .frame(width: 16, height: 16)
                    }
                    .disabled(model.isBusy("save_routes"))
                    .help(model.tr("Отменить изменения маршрутов", "Revert Route Changes"))
                    .accessibilityLabel(model.tr("Отменить", "Revert"))

                    Button {
                        model.saveCurrentRoutesToConfig()
                    } label: {
                        Image(systemName: "checkmark")
                            .fontWeight(.semibold)
                            .frame(width: 16, height: 16)
                            .symbolEffect(.pulse, options: .repeating, isActive: model.isBusy("save_routes"))
                            .contentTransition(.identity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.isBusy("save_routes"))
                    .help(model.tr("Сохранить текущие маршруты по умолчанию", "Save Current Routes as Default"))
                    .accessibilityLabel(model.tr("Сохранить маршруты", "Save Routes"))
                }
            }
        }

        if holder.section == .rules && authLock.isUnlocked {
            let availRuleTabs = RulesTab.allCases.filter { tab in
                tab != .countries || !configStore.config.selectedProfile.normalizedDirections.isEmpty
            }
            let editableRuleTabs = availRuleTabs.filter { !$0.isSystemTab }
            let systemRuleTabs = availRuleTabs.filter { $0.isSystemTab }
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Picker(model.tr("Настраиваемые правила", "Configurable Rules"), selection: $holder.selectedRulesTab) {
                        ForEach(editableRuleTabs, id: \.self) { tab in
                            Label(tab.title(model.lang), systemImage: tab.icon)
                                .tag(tab)
                        }
                    }
                    .pickerStyle(.inline)

                    Picker(model.tr("Системные правила", "System Rules"), selection: $holder.selectedRulesTab) {
                        ForEach(systemRuleTabs, id: \.self) { tab in
                            Label(tab.title(model.lang), systemImage: tab.icon)
                                .tag(tab)
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: holder.selectedRulesTab.icon)
                        Text(holder.selectedRulesTab.title(model.lang))
                    }
                }
                .help(model.tr("Выбрать категорию правил", "Select rules category"))
            }

            ToolbarItem(placement: .primaryAction) {
                Button {
                    holder.openNewRuleModal()
                } label: {
                    Image(systemName: "plus")
                }
                .disabled(!holder.selectedRulesTab.canAddRule)
                .help(holder.selectedRulesTab == .games
                    ? model.tr("Добавить игру", "Add Game")
                    : model.tr("Добавить правило", "Add Rule"))
                .accessibilityLabel(holder.selectedRulesTab == .games
                    ? model.tr("Добавить игру", "Add Game")
                    : model.tr("Добавить правило", "Add Rule"))
            }

            let selRuleProf = configStore.config.selectedProfile
            if holder.hasUnsavedRuleChanges(for: selRuleProf) {
                if #available(macOS 26.0, *) {
                    ToolbarSpacer(.fixed, placement: .primaryAction)
                }

                ToolbarItemGroup(placement: .primaryAction) {
                    Button {
                        holder.revertRuleChanges(for: selRuleProf.id, model: model)
                    } label: {
                        Image(systemName: "arrow.uturn.backward")
                            .frame(width: 16, height: 16)
                    }
                    .disabled(model.isEngineLocked || model.isBusy("clash_apply"))
                    .help(model.tr("Отменить изменения правил", "Revert Rule Changes"))
                    .accessibilityLabel(model.tr("Отменить", "Revert"))

                    Button {
                        holder.saveRuleChanges(for: selRuleProf.id, store: configStore, model: model)
                    } label: {
                        Image(systemName: "checkmark")
                            .fontWeight(.semibold)
                            .frame(width: 16, height: 16)
                            .symbolEffect(.pulse, options: .repeating, isActive: model.isEngineLocked || model.isBusy("clash_apply"))
                            .contentTransition(.identity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.isEngineLocked || model.isBusy("clash_apply"))
                    .help(model.tr("Сохранить и применить изменения правил", "Save & Apply Rule Changes"))
                    .accessibilityLabel(model.tr("Сохранить правила", "Save Rules"))
                }
            }
        }

        if holder.section == .profileParams && authLock.isUnlocked {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    holder.showCreateProfileSheet = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "plus")
                        Text(model.tr("Новый профиль", "New Profile"))
                    }
                    .padding(.horizontal, 4)
                }
                .help(model.tr("Создать новый профиль маршрутизации", "Create new routing profile"))
            }
        }

        if holder.section == .subscriptions && authLock.isUnlocked {
            if !configStore.config.subscriptions.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        model.refreshAllSubscriptionsNow(silent: false)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.triangle.2.circlepath")
                                .symbolEffect(.rotate, options: .repeating, isActive: model.subRefreshRunning)
                            Text(model.tr("Обновить все", "Refresh All"))
                        }
                        .padding(.horizontal, 4)
                    }
                    .disabled(model.subRefreshRunning)
                    .help(model.tr("Проверить и обновить все активные подписки VPN", "Verify and refresh all active VPN subscriptions"))
                }

                if #available(macOS 26.0, *) {
                    ToolbarSpacer(.fixed, placement: .primaryAction)
                }
            }

            ToolbarItem(placement: .primaryAction) {
                Button {
                    holder.openNewSubscriptionModal()
                } label: {
                    Image(systemName: "plus")
                }
                .help(model.tr("Добавить новую подписку VPN", "Add a new VPN subscription"))
                .accessibilityLabel(model.tr("Добавить подписку", "Add Subscription"))
            }
        }

        if holder.section == .vps && configStore.config.hasConfiguredVps && authLock.isUnlocked {
            let sshUnavailable = vpsMonitor.isSyncingKeys || vpsMonitor.isRebootingVPS || vpsMonitor.isRotatingKeys || vpsMonitor.isCleaningRemoteProfiles || model.isEngineLocked || vpsMonitor.resolvedSshTarget(config: configStore.config).isEmpty
            ToolbarItem(placement: .primaryAction) {
                Button {
                    vpsMonitor.pullKeysFromVPS(configStore: configStore, appState: model)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "key.radiowaves.forward")
                            .symbolEffect(.pulse, options: .repeating, isActive: vpsMonitor.isSyncingKeys)
                        Text(model.tr("Обновить ключи", "Sync Keys"))
                    }
                    .padding(.horizontal, 4)
                }
                .disabled(sshUnavailable)
                .help(model.tr("Синхронизировать ключи, SNI и состояние служб по SSH", "Sync keys, SNI and daemon telemetry over SSH"))
            }

            if #available(macOS 26.0, *) {
                ToolbarSpacer(.fixed, placement: .primaryAction)
            }

            ToolbarItem(placement: .primaryAction) {
                Button {
                    vpsMonitor.open3xuiPanelViaSshTunnel(configStore: configStore, appState: model)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "slider.horizontal.below.rectangle")
                            .symbolEffect(.pulse, options: .repeating, isActive: vpsMonitor.isOpeningPanelTunnel)
                        Text(model.tr("Панель 3x-ui", "3x-ui Panel"))
                    }
                    .padding(.horizontal, 4)
                }
                .disabled(vpsMonitor.isOpeningPanelTunnel || vpsMonitor.resolvedSshTarget(config: configStore.config).isEmpty)
                .help(model.tr("Открыть панель 3x-ui в браузере через локальный SSH-туннель с Auto-SSO", "Open 3x-ui panel via encrypted SSH loopback tunnel with Auto-SSO"))
            }

            if #available(macOS 26.0, *) {
                ToolbarSpacer(.fixed, placement: .primaryAction)
            }

            ToolbarItem(placement: .primaryAction) {
                Button {
                    let ok = confirmDialog(
                        title: model.tr("Перезагрузить VPS?", "Reboot VPS?"),
                        message: model.tr(
                            "Перезагрузка займёт ~30–60 секунд. Во время ребута трафик прокси не уходит в DIRECT.",
                            "Reboot takes ~30–60 seconds. Proxy traffic stays protected without leaking to DIRECT."
                        ),
                        confirmTitle: model.tr("Перезагрузить", "Reboot"),
                        cancelTitle: model.tr("Отмена", "Cancel"),
                        destructive: true
                    )
                    if ok {
                        vpsMonitor.safeRebootVPS(configStore: configStore, appState: model)
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.counterclockwise")
                            .symbolEffect(.rotate, options: .repeating, isActive: vpsMonitor.isRebootingVPS)
                        Text(model.tr("Перезагрузить", "Reboot"))
                    }
                    .padding(.horizontal, 4)
                }
                .disabled(sshUnavailable)
                .help(model.tr("Безопасно перезагрузить VPS (под защитой Kill Switch)", "Safely reboot VPS under Kill Switch protection"))
            }
        }

        if holder.section == .diagnostics && !taskRunner.diagItems.isEmpty {
            let fixableCount = taskRunner.diagItems.filter {
                ($0.status == "err" || $0.status == "warn") && taskRunner.isItemAutoFixable($0, model: model, store: configStore)
            }.count
            ToolbarItemGroup(placement: .primaryAction) {
                if #unavailable(macOS 15.0) {
                    Picker("", selection: $holder.selectedDiagTab) {
                        ForEach(DiagFilterTab.allCases, id: \.self) { t in
                            Text(diagTabLabel(t)).tag(t)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }

                if fixableCount > 0 && !taskRunner.isFixingAll && taskRunner.fixingCheckIds.isEmpty {
                    Button {
                        taskRunner.fixAllDiagnosticIssues(model: model, store: configStore, holder: holder)
                    } label: {
                        Text(model.tr("Исправить всё", "Fix All"))
                            .padding(.horizontal, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(taskRunner.diagRunning)
                    .help(model.tr("Автоматически исправить все найденные проблемы", "Automatically fix all detected issues"))
                }

                Button(action: { taskRunner.runDiagnostics(lang: model.lang) }) {
                    Image(systemName: "arrow.clockwise")
                        .symbolEffect(.rotate, options: .repeating, isActive: taskRunner.diagRunning)
                }
                .disabled(taskRunner.diagRunning || taskRunner.isFixingAll)
                .help(model.tr("Проверить снова", "Re-run Check"))
                .accessibilityLabel(model.tr("Проверить снова", "Re-run Check"))

                Button(action: {
                    let txt = taskRunner.diagItems.map {
                        "[\($0.status.uppercased())] [\($0.groupTitle)] \($0.title): \($0.detail)" + ($0.hint.isEmpty ? "" : "\n  -> \($0.hint)")
                    }.joined(separator: "\n")
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(txt, forType: .string)
                    model.showToast(model.tr("Отчёт скопирован", "Report copied"))
                }) {
                    Image(systemName: "doc.on.doc")
                }
                .help(model.tr("Копировать отчёт", "Copy Report"))
                .accessibilityLabel(model.tr("Копировать отчёт", "Copy Report"))
            }
        }

        if holder.section == .browsers && model.detectedBrowsers.contains(where: { $0.engine != .safari }) {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    model.enablePoliciesForAllBrowsers()
                } label: {
                    Text(model.tr("Политики всем", "Policies for All"))
                        .padding(.horizontal, 5)
                }
                .help(model.tr("Включить защиту WebRTC и DoH во всех обнаруженных браузерах", "Enable WebRTC and DoH hardening in all detected browsers"))

                Button {
                    model.installExtensionsForAllBrowsers()
                } label: {
                    Text(model.tr("Расширения всем", "Extensions for All"))
                        .padding(.horizontal, 5)
                }
                .help(model.tr("Установить рекомендованные расширения во все обнаруженные браузеры", "Install recommended extensions in all detected browsers"))
            }
        }

        if holder.section == .settings {
            ToolbarItem(placement: .primaryAction) {
                HeaderLanguageMenu(model: model)
            }
        }

        if holder.section == .docs && holder.docsCurrentScrollOffset > 24 {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    holder.docsScrollToTopTrigger &+= 1
                } label: {
                    Image(systemName: "arrow.up")
                }
                .help(model.tr("Наверх страницы", "Scroll to Top"))
                .accessibilityLabel(model.tr("Наверх страницы", "Scroll to Top"))
            }
        }
    }

    private func diagTabLabel(_ tab: DiagFilterTab) -> String {
        let title = tab.title(model.lang)
        let count: Int
        switch tab {
        case .all: count = taskRunner.diagItems.count
        case .ok: count = taskRunner.diagItems.filter { $0.status == "ok" }.count
        case .issues: count = taskRunner.diagItems.filter { $0.status == "warn" || $0.status == "err" }.count
        }
        switch tab {
        case .all: return "\(title) · \(count)"
        case .ok, .issues: return count > 0 ? "\(title) · \(count)" : title
        }
    }
}

extension MainAppView {

    private func isSidebarSectionBusy(_ sec: AppSection) -> Bool {
        switch sec {
        case .routes:
            return model.isPingingRoutes || model.isBusy("heal") || model.subRefreshRunning
        case .subscriptions:
            return model.subRefreshRunning || model.subTestRunning || model.isBusy("rules_sync")
        case .vps:
            return vpsMonitor.isSyncingKeys || vpsMonitor.isCheckingHealth || vpsMonitor.isUpdatingStack || vpsMonitor.isProvisioningVPS || vpsMonitor.isRebootingVPS || vpsMonitor.isApplyingLogging
        case .diagnostics:
            return taskRunner.diagRunning || taskRunner.isFixingAll || !taskRunner.fixingCheckIds.isEmpty || taskRunner.fixingDiagActionId != nil
        case .settings:
            return (taskRunner.isRunning && !taskRunner.diagRunning) || model.isBusy("dep_check") || appUpdater.isChecking || appUpdater.isUpdating
        default:
            return false
        }
    }

    private func sidebarSectionDot(for sec: AppSection) -> (color: Color, help: String)? {
        let selProf = configStore.config.selectedProfile
        let isEditingActive = (selProf.id == configStore.config.activeProfileId)
        let effSelMode = configStore.config.effectiveRoutingMode(for: selProf.routingMode, profileId: selProf.id)
        switch sec {
        case .routes:
            if model.wdFrozen {
                return (StatusPalette.red, model.tr("Сеть заблокирована Kill Switch", "Network locked by Kill Switch"))
            }
            guard isEditingActive else { return nil }
            let subZero = effSelMode.usesVpn && configStore.config.hasValidVpnUrlFormat(for: selProf.id) && model.subCachedNodeCount == 0
            if subZero && model.apiConnected && model.hasPhysicalNetwork {
                return (StatusPalette.red, model.tr("Требуется внимание: пуст список серверов подписки", "Attention needed: 0 subscription nodes"))
            }
            if model.apiConnected && model.hasPhysicalNetwork && model.isVpsCompletelyUnreachable {
                return (StatusPalette.red, model.tr("Требуется внимание: недоступен VPS или пуст список серверов", "Attention needed: VPS unreachable or 0 subscription nodes"))
            }
            if model.apiConnected && !model.hasPhysicalNetwork {
                return (StatusPalette.amber, model.tr("Нет Wi‑Fi / Ethernet — ожидание возврата сети", "No Wi‑Fi / Ethernet — waiting for network"))
            }
            if model.hasDetectedRouteIssue {
                return (StatusPalette.amber, model.tr("Обнаружен сбой на одном из маршрутов", "Route issue detected"))
            }
            if !model.changedRouteCategories.isEmpty {
                return (StatusPalette.amber, model.tr("Есть несохранённые изменения маршрутов", "Unsaved route changes"))
            }
            return nil

        case .subscriptions:
            let hasSelSub = configStore.config.hasValidVpnUrlFormat(for: selProf.id)
            if effSelMode.usesVpn && !hasSelSub {
                if effSelMode == .vpnOnly || !configStore.config.hasConfiguredVps || isEditingActive {
                    return (StatusPalette.red, model.tr("Добавь рабочую ссылку подписки VPN", "Add a working VPN subscription URL"))
                }
            }
            if isEditingActive {
                if effSelMode.usesVpn && hasSelSub && model.subRefreshUsingCacheFallback {
                    return (StatusPalette.amber, model.tr("Подписка работает из сохранённого кэша", "Subscription running from cached nodes"))
                }
                if model.needsVpnSetupAttention {
                    return (StatusPalette.red, model.tr("Добавь рабочую ссылку подписки VPN", "Add a working VPN subscription URL"))
                }
            }
            return nil

        case .vps:
            guard effSelMode.usesVps || configStore.config.hasConfiguredVps else { return nil }
            let vpsIssues = vpsMonitor.activePersistentIssues(config: configStore.config, lang: model.lang)
            if let err = vpsMonitor.lastError, !err.isEmpty {
                return (StatusPalette.red, err)
            }
            if effSelMode.usesVps && model.apiConnected && model.hasPhysicalNetwork && model.isVpsCompletelyUnreachable {
                return (StatusPalette.red, model.tr("Оба транспорта VPS сейчас не отвечают", "Both VPS transports unreachable"))
            }
            if let crit = vpsIssues.first(where: { $0.severity == "err" }) {
                return (StatusPalette.red, crit.title)
            }
            if let warn = vpsIssues.first {
                return (StatusPalette.amber, warn.title)
            }
            if configStore.config.hasConfiguredVps && configStore.config.selfSniEnabled && VPSMonitor.isForeignOrMissingSni(configStore.config.effectiveServerName, serverIp: configStore.config.serverIp) {
                return (StatusPalette.amber, model.tr("Используется временный чужой SNI — привяжи собственный домен Self-SNI", "Temporary foreign SNI active — bind your own Self-SNI domain"))
            }
            let reb = vpsMonitor.rebootRecommendation(lang: model.lang)
            if reb.status == "warn" {
                return (StatusPalette.amber, reb.text)
            }
            return nil

        case .diagnostics:
            guard !taskRunner.diagItems.isEmpty else { return nil }
            let errCount = taskRunner.diagItems.filter { $0.status == "err" }.count
            if errCount > 0 {
                return (StatusPalette.red, model.tr("Ошибок в диагностике: \(errCount)", "Diagnostic errors: \(errCount)"))
            }
            let warnCount = taskRunner.diagItems.filter { $0.status == "warn" }.count
            if warnCount > 0 {
                return (StatusPalette.amber, model.tr("Предупреждений в диагностике: \(warnCount)", "Diagnostic warnings: \(warnCount)"))
            }
            return nil

        case .browsers:
            let unconfigured = model.detectedBrowsers.filter { $0.engine != .safari && !model.effectiveBrowserConfigured($0) }
            if !unconfigured.isEmpty {
                return (StatusPalette.amber, model.tr("Не у всех браузеров включены политики защиты WebRTC / DoH (\(unconfigured.count))", "Privacy policies not enabled for \(unconfigured.count) browser(s)"))
            }
            return nil

        case .settings:
            if !model.coreDaemonInstalled || !model.wdInstalled {
                return (StatusPalette.red, model.tr("Фоновые службы туннеля и Kill Switch не установлены", "Core & Kill Switch daemons not installed"))
            }
            if model.wdLegacy || model.yamlSyncState != .upToDate {
                return (StatusPalette.amber, model.tr("Доступно обновление служб или пересборка профиля", "Daemon or profile rebuild needed"))
            }
            if appUpdater.status.hasUpdate || model.singBoxUpdateAvailable || model.mihomoUpdateAvailable || model.luluUpdateAvailable {
                return (StatusPalette.amber, model.tr("Доступно обновление приложения или компонентов", "App or component updates available"))
            }
            if model.isCaptivePortalActive {
                return (StatusPalette.amber, model.tr("Активна 5-минутная пауза для входа в гостевой Wi‑Fi", "5-minute Captive Wi‑Fi pause active"))
            }
            return nil

        case .rules:
            if holder.hasUnsavedRuleChanges(for: configStore.config.selectedProfile) {
                return (StatusPalette.amber, model.tr("Есть несохранённые изменения правил", "Unsaved rule changes"))
            }
            return nil

        case .setup, .profileParams, .docs:
            return nil
        }
    }

    private func sidebarRow(_ sec: AppSection) -> some View {
        let isSelected = (holder.section == sec)
        let isWindowActive = (controlActiveState != .inactive)
        let isFocused = (holder.navFocus == .mainSidebar)
        let isEmphasized = isSelected && isWindowActive && isFocused
        let isBusy = isSidebarSectionBusy(sec)
        let statusDot = sidebarSectionDot(for: sec)
        let backgroundFill: Color = {
            if isSelected {
                return isEmphasized ? Color.accentColor : Color(nsColor: .tertiarySystemFill)
            }
            return Color.clear
        }()
        let rowColor: Color = {
            if isSelected {
                if isEmphasized {
                    return Color(nsColor: .alternateSelectedControlTextColor)
                }
                return isWindowActive ? Color.accentColor : Color.accentColor.opacity(0.32)
            }
            return isWindowActive ? Color.primary : Color.primary.opacity(0.45)
        }()

        return Button {
            if holder.section != sec {
                var t = Transaction()
                t.disablesAnimations = true
                withTransaction(t) {
                    holder.section = sec
                }
            }
            holder.focusMainSidebar()
        } label: {
            HStack(spacing: 8) {
                ZStack {
                    if isBusy {
                        SmallSpinnerView(size: 13)
                            .colorScheme(isEmphasized ? .dark : colorScheme)
                    } else {
                        Image(systemName: sec.icon)
                            .font(.system(size: 13.5, weight: .regular))
                    }
                }
                .frame(width: 18, height: 18)

                Text(sec.title(model.lang))
                    .font(.body)
                    .lineLimit(1)

                Spacer(minLength: 6)

                if let dot = statusDot {
                    Circle()
                        .fill(dot.color.opacity(isWindowActive ? 1.0 : 0.55))
                        .frame(width: 7, height: 7)
                        .background(
                            Circle()
                                .fill(Color.white.opacity(isEmphasized ? 0.96 : 0))
                                .padding(-1)
                        )
                        .frame(width: 10, height: 10)
                        .help(dot.help)
                }
            }
            .foregroundStyle(rowColor)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(backgroundFill)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .allowsHitTesting(!isEmphasized)
    }

    @ViewBuilder
    private var detailView: some View {
        switch holder.section {
        case .routes:
            RoutesUnifiedView(model: model, store: configStore, vps: vpsMonitor, holder: holder)
        case .rules:
            if authLock.isUnlocked {
                RulesUnifiedView(
                    model: model,
                    store: configStore,
                    holder: holder
                )
            } else {
                PrivacyLockGate(
                    auth: authLock,
                    lang: model.lang,
                    title: model.tr("Правила скрыты", "Rules Locked"),
                    subtitle: model.tr(
                        "Подтверди Touch ID или пароль Mac, чтобы просматривать и редактировать правила маршрутизации.",
                        "Authenticate with Touch ID or Mac password to view and edit routing rules."
                    )
                ) {
                    EmptyView()
                }
            }
        case .setup:
            PrivacyLockGate(
                auth: authLock,
                lang: model.lang,
                title: model.tr("Установки устройств скрыты", "Client Setup Locked"),
                subtitle: model.tr(
                    "Подтверди Touch ID или пароль Mac, чтобы просматривать секретные ссылки и QR-коды для телефона, ТВ и роутера.",
                    "Authenticate with Touch ID or Mac password to view secret links and QR codes for phone, TV, and router."
                )
            ) {
                SetupAndUpdatesView(model: model, store: configStore, vps: vpsMonitor, holder: holder)
            }
        case .profileParams:
            PrivacyLockGate(
                auth: authLock,
                lang: model.lang,
                title: model.tr("Параметры профиля скрыты", "Profile Parameters Locked"),
                subtitle: model.tr(
                    "Подтверди Touch ID или пароль Mac, чтобы просматривать и менять параметры профиля.",
                    "Authenticate with Touch ID or Mac password to view and edit profile parameters."
                )
            ) {
                ProfileParametersView(model: model, store: configStore, vps: vpsMonitor, holder: holder)
            }
        case .subscriptions:
            PrivacyLockGate(
                auth: authLock,
                lang: model.lang,
                title: model.tr("Подписки VPN скрыты", "VPN Subscriptions Locked"),
                subtitle: model.tr(
                    "Подтверди Touch ID или пароль Mac, чтобы просматривать и менять ссылки подписок.",
                    "Authenticate with Touch ID or Mac password to view and edit subscription URLs."
                )
            ) {
                SubscriptionsUnifiedView(model: model, store: configStore, holder: holder)
            }
        case .vps:
            PrivacyLockGate(
                auth: authLock,
                lang: model.lang,
                title: model.tr("VPS и ключи скрыты", "VPS & Keys Locked"),
                subtitle: model.tr(
                    "Подтверди Touch ID или пароль Mac, чтобы просматривать ключи и управлять сервером.",
                    "Authenticate with Touch ID or Mac password to view server keys and manage VPS."
                )
            ) {
                VPSMonitorAndKeysView(model: model, vps: vpsMonitor, store: configStore)
            }
        case .diagnostics:
            InAppDiagnosticsView(model: model, store: configStore, runner: taskRunner, holder: holder)
        case .browsers:
            BrowsersUnifiedView(model: model, server: model.browserTestServer)
        case .docs:
            InAppDocsReaderView(model: model, holder: holder)
        case .settings:
            SettingsUnifiedView(model: model, runner: taskRunner, store: configStore, appUpdater: appUpdater, authLock: authLock)
        }
    }
}

// MARK: - Sidebar Bottom Protection Tiles (Calm Neutral Grey Cards + Crisp Status Dot on Title)
private struct SidebarStatusDot: View {
    let color: Color

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 7, height: 7)
            .animation(.easeInOut(duration: 0.18), value: color)
    }
}

struct SidebarProtectionTiles: View {
    @ObservedObject var model: AppState
    @ObservedObject var authLock: AuthLockManager

    private var vpnDotColor: Color {
        guard model.clashInstalled else { return Color.secondary.opacity(0.42) }
        if model.isCaptivePortalActive { return StatusPalette.amber }
        if model.clashConnected { return StatusPalette.green }
        if model.effectiveClashOn { return StatusPalette.amber }
        return Color.secondary.opacity(0.42)
    }

    private var ksDotColor: Color {
        guard model.wdInstalled else { return Color.secondary.opacity(0.42) }
        if model.wdFrozen { return StatusPalette.red }
        if model.isCaptivePortalActive { return StatusPalette.amber }
        if model.wdDisabled { return Color.secondary.opacity(0.42) }
        return model.wdArmed ? StatusPalette.green : StatusPalette.amber
    }

    private var luluDotColor: Color {
        guard model.luluInstalled else { return Color.secondary.opacity(0.42) }
        return (!model.luluExtActive || model.luluPaused) ? StatusPalette.red : StatusPalette.green
    }

    private var accessDotColor: Color {
        authLock.isUnlocked ? StatusPalette.amber : Color.secondary.opacity(0.42)
    }

    private var worldRoute: String {
        model.categoryGroups.first(where: { $0.name == "🌍 Мир" })?.now
            ?? model.configStore.config.defaults.world
    }

    private var worldExpectsVpsIp: Bool {
        let actProf = model.configStore.config.activeProfile
        let effMode = model.configStore.config.effectiveRoutingMode(for: actProf.routingMode, profileId: actProf.id)
        return model.clashConnected
            && effMode.usesVps
            && (worldRoute == "VPS" || worldRoute == "VPS (Hysteria2)" || worldRoute.contains("→ VPS"))
    }

    private var networkDotColor: Color {
        if model.wdFrozen { return StatusPalette.red }
        if !model.hasPhysicalNetwork { return StatusPalette.amber }
        if model.externalIpError { return StatusPalette.red }
        if !model.clashConnected || model.externalIp.isEmpty { return Color.secondary.opacity(0.42) }
        if model.isCaptivePortalActive { return StatusPalette.amber }
        let targetIp = model.configStore.config.serverIp.trimmingCharacters(in: .whitespacesAndNewlines)
        if worldExpectsVpsIp && !targetIp.isEmpty {
            return model.externalIp == targetIp ? StatusPalette.green : StatusPalette.amber
        }
        return StatusPalette.green
    }

    private var ipZoneTag: String {
        if model.wdFrozen {
            return model.tr("Офлайн", "Offline")
        }
        if !model.clashConnected {
            return "DIRECT"
        }
        let actProf = model.configStore.config.activeProfile
        let effMode = model.configStore.config.effectiveRoutingMode(for: actProf.routingMode, profileId: actProf.id)
        let targetIp = model.configStore.config.serverIp.trimmingCharacters(in: .whitespacesAndNewlines)
        if effMode.usesVps && !targetIp.isEmpty && model.externalIp == targetIp {
            return "VPS \(model.vpsCountryCode)"
        }
        if worldRoute == "DIRECT" {
            return "DIRECT"
        }
        return "VPN"
    }

    private var vpnStatusExplain: String {
        if !model.clashInstalled {
            return model.tr("Ядро туннеля не установлено.", "Tunnel engine is not installed.")
        }
        if model.isCaptivePortalActive {
            return model.tr(
                "Оранжевый индикатор: туннель на паузе (ещё \(model.captivePortalRemainingSeconds) с) для входа в гостевой Wi‑Fi. После авторизации или таймера включится сам.",
                "Amber: tunnel paused (\(model.captivePortalRemainingSeconds)s left) for Captive Wi‑Fi login; auto-resumes."
            )
        }
        if model.clashConnected {
            return model.tr(
                "Зелёный индикатор: ядро \(model.activeEngineLabel) активно, виртуальный интерфейс TUN поднят, IPv6 выключен, DNS защищён через DoH (Fake‑IP).",
                "Green: \(model.activeEngineLabel) core is active, TUN interface is up, IPv6 disabled, DoH Fake‑IP active."
            )
        }
        if model.effectiveClashOn {
            return model.tr(
                "Оранжевый индикатор: фоновая служба запускает \(model.activeEngineLabel) и поднимает интерфейс TUN…",
                "Amber: background daemon is starting \(model.activeEngineLabel) and bringing up TUN…"
            )
        }
        return model.tr(
            "Серый индикатор: VPN выключен вручную. Пока включён строгий Kill Switch, внешний интернет полностью закрыт — выключи и Kill Switch для прямого выхода (DIRECT).",
            "Grey: VPN is turned off manually. While Strict Kill Switch stays on, external traffic is locked — turn off Kill Switch too for DIRECT."
        )
    }

    private var ksStatusExplain: String {
        if !model.wdInstalled {
            return model.tr(
                "Служба Kill Switch ещё не установлена — нажми кнопку справа для установки.",
                "Kill Switch daemon is not installed yet — click Install on the right."
            )
        }
        if model.wdFrozen {
            if !model.effectiveClashOn {
                return model.tr(
                    "Красный индикатор (строгий режим): VPN выключен, но Kill Switch включён, поэтому внешний интернет полностью заблокирован (работает только локальная сеть и сам демон). Включи VPN или отключи Kill Switch для DIRECT.",
                    "Red (Strict Lockdown): VPN is off while Kill Switch stays on, blocking all external traffic (only LAN and daemon remain open). Connect VPN or disable Kill Switch for DIRECT."
                )
            }
            return model.tr(
                "Красный индикатор: туннель неожиданно оборвался, поэтому фильтр pf мгновенно заблокировал внешний трафик от утечки реального IP. Включи VPN для восстановления.",
                "Red: tunnel dropped unexpectedly, so the pf filter blocked external traffic to prevent IP leaks. Enable VPN to resume."
            )
        }
        if model.isCaptivePortalActive {
            return model.tr(
                "Оранжевый индикатор: охрана временно снята на время авторизации в сети Wi‑Fi отеля или аэропорта.",
                "Amber: temporarily paused for hotel/airport Wi‑Fi portal login."
            )
        }
        if model.wdDisabled {
            return model.tr(
                "Серый индикатор: Kill Switch выключен вручную. При выключенном VPN трафик идёт напрямую через провайдера (DIRECT).",
                "Grey: Kill Switch is turned off manually. With VPN also off, traffic flows cleanly via DIRECT."
            )
        }
        if model.wdArmed {
            return model.tr(
                "Зелёный индикатор: на охране. Изолированный якорь pf следит за интерфейсом туннеля (включая явные DIRECT-правила) и за ~50 мс закроет сеть при обрыве.",
                "Green: armed. Isolated pf anchor guards the active tunnel (explicit DIRECT rules inside routes still pass) and locks external network in ~50ms on drop."
            )
        }
        return model.tr(
            "Оранжевый индикатор: режим ожидания. Автоматически встанет на охрану сразу после включения VPN.",
            "Amber: standby. Automatically arms as soon as VPN connects."
        )
    }

    private var luluStatusExplain: String {
        if !model.luluInstalled {
            return model.tr("Сетевой экран LuLu Firewall не установлен на этом Mac.", "LuLu Firewall is not installed on this Mac.")
        }
        if !model.luluExtActive {
            return model.tr(
                "Красный индикатор: системное расширение LuLu не активно. Открой LuLu и разреши сетевой фильтр в настройках macOS.",
                "Red: LuLu system extension is inactive. Open LuLu and approve its network filter in macOS Settings."
            )
        }
        if model.luluPaused {
            return model.tr(
                "Красный индикатор: фильтрация внутри LuLu поставлена на паузу. Открой LuLu и включи защиту.",
                "Red: LuLu filtering is currently paused. Open LuLu to re-enable protection."
            )
        }
        return model.tr(
            "Зелёный индикатор: системное расширение LuLu активно и контролирует исходящие подключения программ macOS.",
            "Green: LuLu network extension is active and inspecting outgoing macOS app connections."
        )
    }

    private var networkStatusExplain: String {
        if model.wdFrozen {
            return model.tr(
                "Красный индикатор: внешняя сеть полностью заблокирована Kill Switch (офлайн). Для выхода в сеть включи VPN или выключи Kill Switch.",
                "Red: external network is locked offline by Kill Switch. Enable VPN or turn off Kill Switch to connect."
            )
        }
        if !model.hasPhysicalNetwork {
            return model.tr(
                "Оранжевый индикатор: нет подключения к Wi‑Fi или Ethernet. Туннель и защита от утечек остаются активными и автоматически восстановят связь, как только сеть появится.",
                "Amber: no Wi‑Fi or Ethernet connection. Tunnel and leak protection stay armed and recover automatically once online."
            )
        }
        if model.externalIpError {
            return model.tr(
                "Красный индикатор: не удалось проверить внешний IPv4. Нажми «IP ↻» или проверь выбранный маршрут «Мир».",
                "Red: external IPv4 check failed. Click “IP ↻” or verify your World route."
            )
        }
        if !model.clashConnected {
            return model.tr(
                "Серый индикатор (DIRECT): туннель и Kill Switch выключены — весь трафик идёт напрямую через провайдера.",
                "Grey (DIRECT): tunnel & Kill Switch are off — all traffic routes directly through your ISP."
            )
        }
        if model.externalIp.isEmpty {
            return model.tr(
                "Серый индикатор: определяю текущий внешний IPv4… Нажми «IP ↻», чтобы обновить вручную.",
                "Grey: checking external IPv4… Click “IP ↻” to refresh manually."
            )
        }
        let targetIp = model.configStore.config.serverIp.trimmingCharacters(in: .whitespacesAndNewlines)
        if worldExpectsVpsIp && !targetIp.isEmpty {
            if model.externalIp == targetIp {
                return model.tr(
                    "Зелёный индикатор: категория «Мир» идёт через твой сервер, и внешний IP совпадает с IP твоего VPS (\(model.vpsCountryCode)).",
                    "Green: World routes through your server and your external IP matches your \(model.vpsCountryCode) VPS."
                )
            }
            return model.tr(
                "Оранжевый индикатор: для категории «Мир» выбран выход через VPS (\(model.vpsCountryCode)), но сейчас определён другой внешний IP. Нажми «IP ↻».",
                "Amber: World is set to exit via your \(model.vpsCountryCode) VPS, but the detected IP differs. Click “IP ↻” to re-check."
            )
        }
        if worldRoute == "DIRECT" {
            return model.tr(
                "Зелёный индикатор: для категории «Мир» выбран прямой маршрут (DIRECT), а остальные категории идут по своим правилам.",
                "Green: World is intentionally set to DIRECT, while other categories follow their own rules."
            )
        }
        return model.tr(
            "Зелёный индикатор: категория «Мир» работает через выбранный сервер подписки VPN.",
            "Green: World traffic is routing cleanly through your selected VPN subscription server."
        )
    }

    private var accessStatusExplain: String {
        if authLock.isUnlocked {
            return model.tr(
                "Оранжевый индикатор: доступ разблокирован (осталось \(authLock.formattedRemaining)). Автоблокировка сработает по таймеру или при закрытии окна.",
                "Amber: unlocked (\(authLock.formattedRemaining) left). Auto-locks on timeout or window close."
            )
        }
        return model.tr(
            "Серый индикатор: ключи VPS, подписки, изменение правил и экспорт профилей закрыты под Touch ID.",
            "Grey: VPS keys, subscriptions, rule edits, and profile exports are locked behind Touch ID."
        )
    }

    var body: some View {
        VStack(spacing: 8) {
            // 1. VPN · sing-box / mihomo
            SidebarTile {
                HStack(spacing: 5) {
                    SidebarStatusDot(color: vpnDotColor)
                    Text("VPN · \(model.activeEngineLabel)")
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                    PeelInfoButton(title: "VPN · \(model.activeEngineLabel)", message: vpnStatusExplain)
                    Spacer(minLength: 4)
                    NativeTahoeSwitch(
                        isOn: Binding(
                            get: { model.effectiveClashOn },
                            set: { model.toggleClash(enable: $0) }
                        ),
                        disabled: !model.clashInstalled,
                        controlSize: .regular
                    )
                }
                .frame(minHeight: 24)
            }

            // 2. Kill Switch (with live TimelineView countdown in Captive Wi-Fi)
            SidebarTile {
                let ksTitle = model.isCaptivePortalActive ? model.tr("Гостевой Wi‑Fi", "Captive Wi‑Fi") : "Kill Switch"
                HStack(spacing: 5) {
                    SidebarStatusDot(color: ksDotColor)
                    Text(ksTitle)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                    if model.isCaptivePortalActive {
                        TimelineView(.periodic(from: .now, by: 1.0)) { _ in
                            let s = model.captivePortalRemainingSeconds
                            Text(String(format: "%d:%02d", s / 60, s % 60))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(StatusPalette.amber)
                        }
                    }
                    PeelInfoButton(title: ksTitle, message: ksStatusExplain)
                    Spacer(minLength: 4)
                    if model.isCaptivePortalActive {
                        SidebarCapsuleButton(
                            fixedWidth: 54,
                            disabled: false,
                            helpText: model.tr("Завершить вход в Wi‑Fi и вернуть защиту", "Finish Wi‑Fi login & restore protection")
                        ) {
                            model.toggleCaptivePortalPause()
                        } content: {
                            Image(systemName: "arrow.uturn.backward")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .accessibilityLabel(model.tr("Вернуть защиту", "Restore protection"))
                    } else if model.wdInstalled {
                        NativeTahoeSwitch(
                            isOn: Binding(
                                get: { model.effectiveWdOn },
                                set: { model.toggleWatchdog(enable: $0) }
                            ),
                            disabled: false,
                            controlSize: .regular
                        )
                    } else {
                        SidebarCapsuleButton(
                            fixedWidth: 54,
                            disabled: false,
                            helpText: model.tr("Установить службы ядра и Kill Switch", "Install core & Kill Switch daemons")
                        ) {
                            model.installSystemDaemonsInApp()
                        } content: {
                            Image(systemName: "arrow.down.to.line")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .accessibilityLabel(model.tr("Установить службы", "Install daemons"))
                    }
                }
                .frame(minHeight: 24)
            }

            // 3. LuLu Firewall
            SidebarTile {
                HStack(spacing: 5) {
                    SidebarStatusDot(color: luluDotColor)
                    Text("LuLu Firewall")
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                    PeelInfoButton(title: "LuLu Firewall", message: luluStatusExplain)
                    Spacer(minLength: 4)
                    SidebarCapsuleButton(
                        fixedWidth: 54,
                        disabled: !model.luluInstalled,
                        helpText: model.tr("Открыть LuLu", "Open LuLu")
                    ) {
                        if let p = model.detectLuluAppPathSync() {
                            NSWorkspace.shared.open(URL(fileURLWithPath: p))
                        }
                    } content: {
                        Text("OPEN")
                    }
                    .accessibilityLabel(model.tr("Открыть LuLu", "Open LuLu"))
                }
                .frame(minHeight: 24)
            }

            // 4. Network (Strict Lockdown Blocked / DIRECT / VPN / VPS)
            SidebarTile {
                let netTitle = model.tr("Сеть", "Network")
                HStack(spacing: 4) {
                    SidebarStatusDot(color: networkDotColor)
                    Text(netTitle)
                        .font(.callout.weight(.medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    PeelInfoButton(title: netTitle, message: networkStatusExplain)
                    Spacer(minLength: 2)
                    HStack(spacing: 4) {
                        SidebarCapsuleButton(
                            disabled: model.isBusy("ip") || model.wdFrozen,
                            helpText: model.tr("Проверить внешний IP", "Check external IP")
                        ) {
                            model.checkExternalIp()
                        } content: {
                            HStack(spacing: 3) {
                                Text("IP")
                                Image(systemName: "arrow.clockwise")
                                    .symbolEffect(.rotate, options: .repeating, isActive: model.isBusy("ip"))
                            }
                        }

                        SidebarCapsuleButton(
                            disabled: model.isBusy("dns"),
                            helpText: model.tr("Сбросить кэш DNS", "Flush DNS cache")
                        ) {
                            model.flushDns()
                        } content: {
                            HStack(spacing: 3) {
                                Text("DNS")
                                Image(systemName: "arrow.triangle.2.circlepath")
                            }
                        }
                    }
                    .layoutPriority(2)
                }
                .frame(minHeight: SidebarCapsuleButtonMetrics.switchSize.height)

                Divider().opacity(0.45)
                HStack(spacing: 4) {
                    Text(ipZoneTag)
                        .font(.caption)
                        .foregroundStyle(model.wdFrozen ? StatusPalette.red : .secondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if model.wdFrozen {
                        Text(model.tr("Заблокировано", "Locked"))
                            .font(.subheadline)
                            .foregroundStyle(StatusPalette.red)
                            .lineLimit(1)
                    } else if !model.externalIp.isEmpty {
                        CopyableValue(
                            value: model.externalIp,
                            lang: model.lang,
                            font: .subheadline.monospacedDigit(),
                            alignment: .trailing,
                            flushTrailing: false
                        )
                        .fixedSize(horizontal: true, vertical: false)
                    } else {
                        Text(model.externalIpSubtitle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(minHeight: 20)
            }

            // 5. Touch ID Access Lock (Hidden completely when disabled in Settings; live 1s TimelineView timer)
            if model.configStore.config.requireBiometricAuth {
                SidebarTile {
                    let accTitle = model.tr("Доступ", "Access")
                    HStack(spacing: 5) {
                        SidebarStatusDot(color: accessDotColor)
                        Text(accTitle)
                            .font(.callout.weight(.medium))
                            .lineLimit(1)
                        PeelInfoButton(title: accTitle, message: accessStatusExplain)
                        if authLock.isUnlocked {
                            TimelineView(.periodic(from: .now, by: 1.0)) { _ in
                                Text(authLock.formattedRemaining)
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength: 4)
                        SidebarCapsuleButton(
                            fixedWidth: 54,
                            disabled: false,
                            helpText: authLock.isUnlocked
                                ? model.tr("Заблокировать доступ", "Lock Access")
                                : model.tr("Разблокировать через Touch ID", "Unlock with Touch ID")
                        ) {
                            if authLock.isUnlocked {
                                authLock.lock()
                            } else {
                                authLock.unlock(reason: model.tr("открыть защищённые настройки", "unlock protected settings"))
                            }
                        } content: {
                            Image(systemName: authLock.isUnlocked ? "lock.open" : "lock")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .accessibilityLabel(
                            authLock.isUnlocked
                                ? model.tr("Заблокировать доступ", "Lock Access")
                                : model.tr("Разблокировать через Touch ID", "Unlock with Touch ID")
                        )
                    }
                    .frame(minHeight: 24)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 10)
        .padding(.top, 4)
    }
}


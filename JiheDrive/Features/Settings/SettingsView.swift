import SwiftUI
import UIKit

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var themeStore: ThemeStore
    @EnvironmentObject private var videoStore: VideoBackdropStore
    @EnvironmentObject private var wallpaperStore: WallpaperStore
    @EnvironmentObject private var appearance: AppearanceStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.activeMainTab) private var activeMainTab

    @State private var showPicker = false
    @State private var showTheme = false
    @State private var showBattery = false
    @State private var showDashboardWallpaper = false
    @State private var showSigninDetail = false
    @State private var showCoffee = false
    @State private var showDiagnostics = false
    @State private var showOTA = false
    @State private var showFirmwareDownload = false
    @State private var showSystemSurfaces = false
    @State private var showEnhancedTools = false
    @State private var showAccountCenter = false
    @State private var showHomeLayout = false
    @State private var showCache = false
    @State private var showEvents = false
    @State private var showAccent = false
    @State private var showCarPhoto = false
    @State private var showDemo = false
    @State private var showScreenMirror = false
    @State private var showNFC = false
    @State private var showManual = false
    @ObservedObject private var signin = SigninStore.shared
    @StateObject private var profileStore = UserProfileStore()

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 0) {
                LargeTitle("我的")
                    .staggerIn(0)

                accountCard.staggerIn(1)

                SectionHeader("车辆")
                vehicleSection.staggerIn(2)

                SectionHeader("外观")
                appearanceSection.staggerIn(3)

                SectionHeader("个性化")
                personalSection.staggerIn(4)

                SectionHeader("系统诊断")
                diagnosticsSection.staggerIn(5)

                SectionHeader("支持")
                coffeeSection.staggerIn(6)

                logoutButton
                    .padding(.top, 24)
                    .staggerIn(7)
            }
            .padding(.horizontal, Theme.page)
            .padding(.top, 8)
            .padding(.bottom, 118)
        }
        .animation(nil, value: appearance.resolvedScheme)
        .task(id: activeMainTab) {
            guard activeMainTab == .settings else { return }
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard !Task.isCancelled, activeMainTab == .settings else { return }
            async let sign: Void = signin.refresh()
            async let profile: Void = profileStore.refresh(vin: model.selectedVehicle?.vinNo)
            _ = await (sign, profile)
            signin.startAutoSigninLoop()
            await signin.autoSigninIfNeeded()
        }
        .onChange(of: model.selectedVehicle?.vinNo) { _ in
            guard activeMainTab == .settings else { return }
            Task { await profileStore.refresh(vin: model.selectedVehicle?.vinNo) }
        }
        .onChange(of: scenePhase) { phase in
            guard phase == .active, activeMainTab == .settings else { return }
            Task {
                await signin.refresh()
                await signin.autoSigninIfNeeded()
            }
        }
        .sheet(isPresented: $showPicker) {
            VehiclePickerSheet()
        }
        .sheet(isPresented: $showTheme) {
            ThemeSheet()
        }
        .sheet(isPresented: $showDashboardWallpaper) {
            if let vehicle = model.selectedVehicle {
                DashboardWallpaperSheet(vehicle: vehicle)
            }
        }
        .sheet(isPresented: $showBattery) {
            if let vehicle = model.selectedVehicle {
                BatterySheet(vehicle: vehicle)
            }
        }
        .sheet(isPresented: $showSigninDetail) {
            TasksPageView(nickname: profileStore.profile?.nickName ?? "极核骑手")
        }
        .sheet(isPresented: $showCoffee) {
            DeveloperSupportSheet()
        }
        .sheet(isPresented: $showDiagnostics) {
            SystemDiagnosticsView()
                .sheetChrome()
        }
        .sheet(isPresented: $showOTA) {
            NavigationStack {
                KeyOTAPushView()
                    .toolbar {
                        ToolbarItem(placement: .navigationBarLeading) {
                            Button("完成") { showOTA = false }
                        }
                    }
            }
            .sheetChrome()
        }
        .sheet(isPresented: $showFirmwareDownload) {
            FirmwareDownloadView(onOpenOTA: {
                showOTA = true
            })
            .sheetChrome()
        }
        .sheet(isPresented: $showSystemSurfaces) {
            SystemSurfacesView()
                .sheetChrome()
        }
        .sheet(isPresented: $showEnhancedTools) {
            EnhancedToolsView()
                .sheetChrome()
        }
        .sheet(isPresented: $showAccountCenter) {
            AccountCenterView().environmentObject(model)
        }
        .sheet(isPresented: $showHomeLayout) {
            HomeLayoutView()
        }
        .sheet(isPresented: $showCache) {
            CacheManagementView()
        }
        .sheet(isPresented: $showEvents) {
            EventCenterView()
        }
        .sheet(isPresented: $showAccent) {
            AccentPickerView()
        }
        .sheet(isPresented: $showCarPhoto) {
            CarPhotoEditorView()
        }
        .sheet(isPresented: $showDemo) {
            DemoModeView().environmentObject(model)
        }
        .sheet(isPresented: $showScreenMirror) {
            ScreenMirrorView()
        }
        .sheet(isPresented: $showNFC) {
            NFCUnlockView().environmentObject(model)
        }
        .sheet(isPresented: $showManual) {
            UserManualView()
        }
    }

    // MARK: - 系统诊断

    private var diagnosticsSection: some View {
        AppleCard(padding: EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16)) {
            VStack(spacing: 0) {
                row(
                    icon: "stethoscope",
                    title: "系统诊断",
                    detail: "高级工具"
                ) {
                    showDiagnostics = true
                }
                HairLine()
                row(
                    icon: "arrow.up.circle.fill",
                    title: "OTA升级",
                    detail: "10086 · WiFi 推送"
                ) {
                    showOTA = true
                }
                HairLine()
                row(
                    icon: "arrow.down.circle.fill",
                    title: "固件下载",
                    detail: "AE5i V299 · \(FirmwareCatalog.ae5iV299.sizeText)"
                ) {
                    showFirmwareDownload = true
                }
                HairLine()
                row(
                    icon: "slider.horizontal.3",
                    title: "实用工具与优化",
                    detail: "备份 · 日志 · 性能"
                ) {
                    showEnhancedTools = true
                }

                HairLine().padding(.leading, 44)

                row(
                    icon: "internaldrive.fill",
                    title: "存储与缓存",
                    detail: StorageManager.format(StorageManager.totalBytes())
                ) {
                    showCache = true
                }

                HairLine().padding(.leading, 44)

                row(
                    icon: "rectangle.inset.filled.and.person.filled",
                    title: "整屏镜像",
                    detail: ReplayKitMirrorHost.shared.isReceiving ? "接收中" : "系统屏幕投到车机"
                ) {
                    showScreenMirror = true
                }

                HairLine().padding(.leading, 44)

                row(
                    icon: "bell.badge.fill",
                    title: "事件提醒",
                    detail: EventReminderService.shared.unreadCount > 0 ? "\(EventReminderService.shared.unreadCount) 条今日提醒" : "胎压 · 充电 · 电量"
                ) {
                    showEvents = true
                }
            }
        }
    }

    // MARK: - 外观

    private var appearanceSection: some View {
        AppleCard(padding: EdgeInsets(top: 14, leading: 14, bottom: 14, trailing: 14)) {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    ForEach(AppAppearance.allCases) { mode in
                        appearanceChip(mode)
                    }
                }
                HairLine()
                    .padding(.vertical, 10)
                row(
                    icon: "paintbrush.fill",
                    title: "主题色",
                    detail: AccentStore.shared.accent.title
                ) {
                    showAccent = true
                }
                HairLine()
                    .padding(.vertical, 10)
                row(
                    icon: "rectangle.3.group",
                    title: "系统展示",
                    detail: "小组件 · 锁屏 · 灵动岛"
                ) {
                    showSystemSurfaces = true
                }
            }
        }
    }

    private func appearanceChip(_ mode: AppAppearance) -> some View {
        let selected = appearance.mode == mode
        return Button {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { appearance.mode = mode }
        } label: {
            VStack(spacing: 6) {
                Image(systemName: mode.icon)
                    .font(.system(size: 16, weight: .semibold))
                Text(mode.title)
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(selected ? Color.white : Theme.label)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Theme.surfaceAlt)
                    if selected {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Theme.brand, Color(hex: 0x4B5BFF)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle(scale: 0.96, brightness: 0))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: - 账号（用户属性卡）

    private var accountCard: some View {
        ProfileUserCardView(
            profile: profileStore.profile,
            signinDays: signin.streakDays > 0 ? signin.streakDays : nil,
            onTasks: { showSigninDetail = true },
            onSignin: { showSigninDetail = true }
        )
    }

    // MARK: - 车辆

    private var vehicleSection: some View {
        AppleCard(padding: EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16)) {
            VStack(spacing: 0) {
                row(
                    icon: "person.crop.circle.fill",
                    title: "账号与凭证",
                    detail: AccountVault.shared.accounts.isEmpty ? "多账号 · 加密备份" : "\(AccountVault.shared.accounts.count) 个账号"
                ) {
                    showAccountCenter = true
                }

                HairLine().padding(.leading, 44)

                row(
                    icon: "wave.3.right.circle.fill",
                    title: "NFC 感应解锁",
                    detail: NFCCardStore.shared.cards.isEmpty ? "绑定卡片 UID" : "\(NFCCardStore.shared.cards.count) 张卡"
                ) {
                    showNFC = true
                }

                HairLine().padding(.leading, 44)

                row(
                    icon: "car.2",
                    title: "车辆管理",
                    detail: model.vehicles.count > 1 ? "\(model.vehicles.count) 台" : (model.selectedVehicle?.name ?? "暂无")
                ) {
                    if !model.vehicles.isEmpty { showPicker = true }
                }

                HairLine().padding(.leading, 44)

                row(
                    icon: "battery.75percent",
                    title: "电池信息",
                    detail: (model.batteriesBelongToSelected ? model.batteries.first : nil).map { "\($0.level)% · \($0.stateText)" } ?? "未读取"
                ) {
                    showBattery = true
                }

                HairLine().padding(.leading, 44)

                plainRow(
                    icon: "point.topleft.down.to.point.bottomright.curvepath",
                    title: "最后位置",
                    detail: model.selectedVehicle?.coordinate == nil ? "未上报" : "车辆页查看地图"
                )
            }
        }
    }

    // MARK: - 个性化

    private var personalSection: some View {
        AppleCard(padding: EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16)) {
            VStack(spacing: 0) {
                row(
                    icon: "paintpalette.fill",
                    title: "车辆背景主题",
                    detail: backdropDetail
                ) {
                    showTheme = true
                }

                HairLine().padding(.leading, 44)

                row(
                    icon: "photo.on.rectangle",
                    title: "仪表壁纸",
                    detail: ""
                ) {
                    if model.selectedVehicle != nil {
                        showDashboardWallpaper = true
                    }
                }

                HairLine().padding(.leading, 44)

                row(
                    icon: "car.side.fill",
                    title: "自定义车图",
                    detail: CarPhotoStore.hasPhoto() ? "已设置透明车图" : "自动抠图"
                ) {
                    showCarPhoto = true
                }

                HairLine().padding(.leading, 44)

                row(
                    icon: "rectangle.3.group.bubble.left.fill",
                    title: "首页卡片布局",
                    detail: "排序 · 隐藏"
                ) {
                    showHomeLayout = true
                }
            }
        }
    }

    private var backdropShort: String {
        themeStore.displayName
    }

    private var backdropDetail: String {
        switch themeStore.selection {
        case .video:
            return videoStore.hasVideo ? "视频 · 循环播放" : "视频未设置"
        case .photo:
            return wallpaperStore.hasWallpaper ? "照片" : "照片未设置"
        case .animated(let kind):
            return "动态 · \(kind.name)"
        case .builtin(let wallpaper):
            return "内置 · \(wallpaper.name)"
        case .theme(let theme):
            return "云端 · \(theme.name)"
        }
    }

    private var coffeeSection: some View {
        AppleCard(padding: EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16)) {
            VStack(spacing: 0) {
                row(
                    icon: "book.closed.fill",
                    title: "使用说明书",
                    detail: "全功能指南 · 随版本更新"
                ) {
                    showManual = true
                }

                HairLine().padding(.leading, 44)

                row(
                    icon: "cup.and.saucer.fill",
                    title: "请我喝杯咖啡",
                    detail: ""
                ) {
                    showCoffee = true
                }

                HairLine().padding(.leading, 44)

                row(
                    icon: "play.rectangle.fill",
                    title: "演示模式",
                    detail: DemoMode.shared.isOn ? "已开启" : "不联网看界面"
                ) {
                    showDemo = true
                }

                HairLine().padding(.leading, 44)

                row(
                    icon: "arrow.down.circle.fill",
                    title: "更新发布页",
                    detail: appVersionText
                ) {
                    UIApplication.shared.open(DeveloperSupport.releases)
                }
            }
        }
    }

    /// 右列展示当前包版本，点击行打开 GitHub Releases latest。
    private var appVersionText: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        return version.isEmpty ? "GitHub" : "GitHub · v\(version)"
    }

    private var logoutButton: some View {
        Button {
            withAnimation(Motion.spring) {
                model.logout()
            }
        } label: {
            Text("退出登录")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.red)
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .background(
                    RoundedRectangle(cornerRadius: Theme.buttonRadius, style: .continuous)
                        .fill(Theme.surface)
                )
                .shadow(color: Theme.cardShadow, radius: 24, x: 0, y: 4)
        }
        .buttonStyle(PressableStyle(scale: 0.99, brightness: 0))
    }

    // MARK: - 行

    private func row(
        icon: String,
        title: String,
        detail: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.brand)
                    .frame(width: 28, height: 28)

                Text(title)
                    .font(.system(size: 17))
                    .foregroundStyle(Theme.label)

                Spacer(minLength: 6)

                Text(detail)
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.secondary)
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)

                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.tertiary)
            }
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle(scale: 0.99, brightness: 0))
    }

    private func plainRow(
        icon: String,
        title: String,
        detail: String
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Theme.secondary)
                .frame(width: 28, height: 28)

            Text(title)
                .font(.system(size: 17))
                .foregroundStyle(Theme.label)

            Spacer(minLength: 6)

            Text(detail)
                .font(.system(size: 15))
                .foregroundStyle(Theme.secondary)
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(minHeight: 48)
    }
}

// MARK: - 请我喝杯咖啡

private struct DeveloperSupportSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    if let image = UIImage(named: "support-alipay.png") {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: 360)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .onTapGesture(perform: openAlipay)
                            .accessibilityLabel("支付宝收款码，轻点打开支付宝")
                    }

                    Button(action: openAlipay) {
                        Label("打开支付宝", systemImage: "arrow.up.right")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: 360)
                            .frame(height: 50)
                            .background(Color.blue, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(20)
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle("请我喝杯咖啡")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    private func openAlipay() {
        UIApplication.shared.open(DeveloperSupport.alipay)
    }
}

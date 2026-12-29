import SwiftUI

/// 应用内使用说明书：随版本更新，入口在「我的」页「请我喝杯咖啡」上方。
struct UserManualView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var expanded: Set<String> = []

    private static let manualVersion = "1.0.60 · Build 69"

    private let groups: [ManualGroup] = [
        ManualGroup(title: "开始使用", icon: "sparkles", sections: [
            ManualSection(
                id: "login",
                icon: "person.crop.circle.fill",
                title: "登录与车辆管理",
                summary: "手机号验证码登录极核账号，自动同步名下车辆与分享车辆。",
                steps: [
                    "在登录页输入手机号获取验证码并登录。",
                    "进入「我的 → 车辆管理」查看全部车辆，点选卡片切换当前车辆。",
                    "首页顶部显示当前车辆；下拉页面或回到前台会自动刷新车况。",
                    "「我的 → 账号与凭证」可保存多个账号、切换账号并导出加密备份。"
                ]
            ),
            ManualSection(
                id: "demo",
                icon: "play.rectangle.fill",
                title: "演示模式",
                summary: "不联网、不写 Keychain，用本机假数据预览全部界面。",
                steps: [
                    "进入「我的 → 演示模式」点「开启演示模式」。",
                    "首页会出现「AE5i Pro · 演示车」，电量 78%、胎压 2.35/2.45 bar。",
                    "退出演示模式后自动恢复真实账号并重新加载车辆。"
                ]
            ),
        ]),
        ManualGroup(title: "首页与车辆", icon: "car.fill", sections: [
            ManualSection(
                id: "home-layout",
                icon: "rectangle.3.group.bubble.left.fill",
                title: "首页卡片布局",
                summary: "拖动排序、左滑隐藏首页卡片，改动立即生效。",
                steps: [
                    "进入「我的 → 首页卡片布局」。",
                    "点右上角「编辑」后拖动右侧把手调整顺序。",
                    "左滑某一行可隐藏 / 显示卡片，底部可「恢复默认布局」。"
                ]
            ),
            ManualSection(
                id: "car-photo",
                icon: "car.side.fill",
                title: "自定义透明车图",
                summary: "从相册选车图，自动抠成透明 PNG 叠在首页车辆卡片上。",
                steps: [
                    "进入「我的 → 自定义车图」。",
                    "点「从相册选择车图」，iOS 17+ 会自动调用前景抠图。",
                    "预览确认后点「保存为首页车图」，首页立即生效。",
                    "低版本或抠图失败会回退原图并提示；可随时「恢复默认」。"
                ]
            ),
            ManualSection(
                id: "archive",
                icon: "doc.text.magnifyingglass",
                title: "车辆档案",
                summary: "汇总车辆主页、电池信息接口的全部字段，支持搜索和复制。",
                steps: [
                    "首页进入车辆详情 →「车辆档案」。",
                    "顶部搜索框可按字段名或值筛选。",
                    "点某一项复制该值，右上角可一次复制全部档案。"
                ]
            ),
            ManualSection(
                id: "shortcuts",
                icon: "square.stack.3d.up.fill",
                title: "快捷指令与小组件",
                summary: "桌面小组件和系统快捷指令可直接锁车、解锁、开坐垫、寻车、鸣笛。",
                steps: [
                    "长按桌面添加「ZEENO / 极核智行」小组件（小 / 中 / 大）。",
                    "小组件控制条的锁车、解锁按钮为显式指令，不依赖过期快照。",
                    "打开系统「快捷指令」App，搜索「ZEENO」可添加锁车、解锁、开坐垫、寻车、鸣笛动作。",
                    "动作的 VIN 参数留空时使用当前选中车辆。"
                ]
            ),
        ]),
        ManualGroup(title: "仪表、主题与投屏", icon: "rectangle.on.rectangle", sections: [
            ManualSection(
                id: "theme",
                icon: "paintpalette.fill",
                title: "主题与扩展主题",
                summary: "内置主题、自定义壁纸与远程扩展主题都可在仪表自定义页切换。",
                steps: [
                    "进入「我的 → 车辆背景主题」选 App 背景主题。",
                    "进入「我的 → 仪表壁纸」选择仪表主题。",
                    "右上角「扩展 / HUD」可管理远程扩展主题，下载后点主题卡切换。",
                    "扩展主题支持实时预览；仪表端会按 1024×600 渲染。"
                ]
            ),
            ManualSection(
                id: "accent",
                icon: "paintbrush.fill",
                title: "主题色",
                summary: "只替换主强调色，告警红、状态绿、提醒橙保持语义不变。",
                steps: [
                    "进入「我的 → 主题色」。",
                    "在 7 个预设色中点选，顶部预览与全 App 强调色立即更新。",
                    "重启 App 后仍保留上次选择。"
                ]
            ),
            ManualSection(
                id: "nav-cast",
                icon: "location.north.line.fill",
                title: "导航投屏到车机",
                summary: "用系统地图规划路线，把路线指引渲染成 1024×600 推到车机。",
                steps: [
                    "先启动车机投屏或连接 CarPlay。",
                    "车辆页地图右上角点「导航投屏到车机」。",
                    "输入目的地或点「车辆位置 / 附近充电站」，等待规划完成。",
                    "点「开始投屏到车机」；需要结束时回页面点「停止导航投屏」。"
                ]
            ),
            ManualSection(
                id: "screen-mirror",
                icon: "rectangle.inset.filled.and.person.filled",
                title: "整屏镜像",
                summary: "用 ReplayKit 把 iPhone 整屏 H.264 投到车机，优先级高于 App 内投屏。",
                steps: [
                    "先启动车机投屏或 CarPlay。",
                    "进入「我的 → 整屏镜像」。",
                    "点蓝色圆环里的系统录屏按钮，选择「ZEENO 镜像」开始广播。",
                    "停止广播 3 秒后自动回落到 App 内投屏；竖屏内容等比居中显示。"
                ]
            ),
            ManualSection(
                id: "nfc",
                icon: "wave.3.right.circle.fill",
                title: "NFC 感应解锁",
                summary: "绑定 NFC 卡 UID，扫到已绑定卡即可远程解锁车辆。",
                steps: [
                    "进入「我的 → NFC 感应解锁」。",
                    "点「绑定新卡」，把卡片贴近手机顶部完成读取。",
                    "点已绑定卡片的铅笔可重命名，垃圾桶可删除。",
                    "点「感应解锁」并再次贴卡：匹配成功且车辆已上锁时自动解锁。",
                    "需要设备有 NFC 且签名包含 CoreNFC 权限；只保存 UID，不复制门禁卡。"
                ]
            ),
        ]),
        ManualGroup(title: "电池、充电与胎压", icon: "bolt.batteryblock.fill", sections: [
            ManualSection(
                id: "battery",
                icon: "battery.75percent",
                title: "电池详情与多指标历史",
                summary: "查看电量、电压、电流、功率、温度、SOH 与预计充满时间。",
                steps: [
                    "首页点电池卡或「我的 → 电池信息」打开电池详情。",
                    "历史曲线可切换电量 / 电压 / 电流 / 功率 / 温度五个指标。",
                    "在曲线上拖动可查看对应时间的数值气泡。",
                    "数据来自实时采样与历史记录，充电时自动更新剩余时间。"
                ]
            ),
            ManualSection(
                id: "charge",
                icon: "ev.charger.fill",
                title: "充电中心与充电记录",
                summary: "充电中看实时功率、电费与预计充满；结束后保存完整记录。",
                steps: [
                    "首页点「充电中心」进入充电面板。",
                    "充电结束后自动生成一条充电记录（电量、时长、峰均功率、电费、来源）。",
                    "点「充电历史」查看列表与详情曲线；支持单条删除、清空与导出 CSV。",
                    "电量 ≤15% 或充满时会写入「事件提醒」并在开启通知时发本地通知。"
                ]
            ),
            ManualSection(
                id: "tire",
                icon: "circle.hexagongrid.fill",
                title: "胎压与本地趋势",
                summary: "胎压、胎温、阈值告警和本地采样曲线。",
                steps: [
                    "首页点胎压卡打开胎压详情。",
                    "点右上角阈值可修改低压、高压、胎温告警阈值或恢复推荐值。",
                    "「本地趋势」支持前轮 / 后轮切换查看胎压与胎温变化。",
                    "触发低压或胎温告警时会写入事件提醒。"
                ]
            ),
        ]),
        ManualGroup(title: "车控与个性内容", icon: "waveform.and.mic", sections: [
            ManualSection(
                id: "audio",
                icon: "mic.fill",
                title: "自定义音效与现场录音",
                summary: "录制 60 秒内的提示音并裁剪、命名、上传到仪表。",
                steps: [
                    "进入车辆详情 →「自定义音效」。",
                    "点「现场录音」，按住/点按开始录制，最多 60 秒；也可「选择音频文件」。",
                    "录制完成自动进入裁剪页，拖动选区后保存并命名。",
                    "提交到云端列表后可下发到车机播放。"
                ]
            ),
            ManualSection(
                id: "bms",
                icon: "cpu.fill",
                title: "保护板（BMS）读取",
                summary: "支持蚂蚁、彦阳、极空、蓝宝、陆行、嘉佰达，以及实验性的明唐 / 亚迪。",
                steps: [
                    "进入车辆数据 → 保护板，选择对应协议并连接蓝牙。",
                    "页面展示总压、电流、SOC、单体电压、温度与告警位。",
                    "明唐 / 亚迪为实验性只读协议，未验证到有效帧前不会填充数值。"
                ]
            ),
        ]),
        ManualGroup(title: "提醒、存储与诊断", icon: "wrench.and.screwdriver.fill", sections: [
            ManualSection(
                id: "events",
                icon: "bell.badge.fill",
                title: "事件提醒中心",
                summary: "汇总胎压、充电完成、低电量、登录过期、DTC 与系统事件。",
                steps: [
                    "进入「我的 → 事件提醒」。",
                    "顶部开关控制是否发系统本地通知。",
                    "用筛选 Chip 查看不同类别；可单条删除或一键清空，底部可发送测试通知。"
                ]
            ),
            ManualSection(
                id: "cache",
                icon: "internaldrive.fill",
                title: "存储与缓存管理",
                summary: "查看并清理网络资源、3D 模型、OTA 包、日志、临时文件与主题缓存。",
                steps: [
                    "进入「我的 → 存储与缓存」。",
                    "顶部查看已占用与设备剩余空间。",
                    "点分类右侧「清理」，确认后释放空间并提示清理字节数。"
                ]
            ),
            ManualSection(
                id: "carlog",
                icon: "doc.text.fill",
                title: "车机 18080 日志",
                summary: "连接车机热点后读取车机日志，支持单文件或 ZIP 导出。",
                steps: [
                    "手机 Wi-Fi 连接车机热点。",
                    "进入「我的 → 系统诊断 → 实用工具与优化 → 车机固件日志（18080）」。",
                    "自动探测网关地址并列出日志；点单文件导出或「导出全部 ZIP」。",
                    "可一键合并到联合诊断日志一起分享。"
                ]
            ),
            ManualSection(
                id: "ota",
                icon: "arrow.up.circle.fill",
                title: "OTA 与固件下载",
                summary: "通过 Wi-Fi 向仪表推送固件包，或下载 AE5i 固件。",
                steps: [
                    "进入「我的 → OTA升级」，按页面提示连接仪表热点并填写地址。",
                    "选择固件包开始推送，保持 App 在前台直到完成。",
                    "「固件下载」可提前下载固件到本机，再用于 OTA 推送。"
                ]
            ),
            ManualSection(
                id: "account",
                icon: "key.fill",
                title: "账号库与加密备份",
                summary: "保存多个极核账号凭证，用口令加密导出 / 导入。",
                steps: [
                    "进入「我的 → 账号与凭证」。",
                    "点「保存当前账号」收藏当前登录凭证，列表可切换、重命名、删除。",
                    "点「加密导出」设置口令生成 ZEENO-ACCOUNT-VAULT 备份文件。",
                    "导入时输入相同口令即可恢复账号列表。"
                ]
            ),
            ManualSection(
                id: "release-notes",
                icon: "megaphone.fill",
                title: "本版更新（1.0.60）",
                summary: "新增功能与说明书同步更新。",
                steps: [
                    "新增：首页卡片布局、自定义透明车图、车辆档案、快捷指令与显式小组件控制。",
                    "新增：电池多指标曲线、充电记录详情/CSV、胎压阈值与本地趋势、事件提醒中心。",
                    "新增：现场录音、存储与缓存管理、车机 18080 日志、账号库与加密备份、主题色、演示模式。",
                    "新增：导航投屏、ReplayKit 整屏镜像、NFC 感应解锁、明唐 / 亚迪 BMS 实验入口。",
                    "本说明书会随每次新增功能同步更新；入口固定在「我的 → 请我喝杯咖啡」上方。"
                ]
            ),
        ]),
    ]

    private var filtered: [(group: ManualGroup, sections: [ManualSection])] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return groups.map { ($0, $0.sections) } }
        return groups.compactMap { group in
            let hits = group.sections.filter { section in
                section.title.lowercased().contains(q)
                    || section.summary.lowercased().contains(q)
                    || section.steps.contains { $0.lowercased().contains(q) }
            }
            return hits.isEmpty ? nil : (group, hits)
        }
    }

    var body: some View {
        SheetShell(title: "使用说明书", subtitle: "版本 \(Self.manualVersion) · 随新功能同步更新", onClose: { dismiss() }) {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 12) {
                    introCard
                    searchBar
                    if filtered.isEmpty {
                        emptyCard
                    } else {
                        ForEach(Array(filtered.enumerated()), id: \.offset) { _, pair in
                            groupView(pair.group, sections: pair.sections)
                        }
                    }
                    footerCard
                }
                .padding(.horizontal, Theme.page)
                .padding(.top, 10)
                .padding(.bottom, 34)
            }
        }
        .sheetChrome(detents: [.large])
    }

    private var introCard: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(LinearGradient(colors: [Theme.brand, Color(hex: 0x4B5BFF)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 52, height: 52)
                Image(systemName: "book.closed.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(.white)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("ZEENO 全功能指南")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Theme.label)
                Text("共 \(groups.reduce(0) { $0 + $1.sections.count }) 个功能说明 · 点卡片展开步骤")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.separator.opacity(0.4), lineWidth: 0.5))
    }

    private var searchBar: some View {
        HStack(spacing: 9) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.tertiary)
            TextField("搜索功能、设置或关键词", text: $query)
                .font(.system(size: 14.5))
                .foregroundStyle(Theme.label)
                .autocorrectionDisabled()
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.tertiary)
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 44)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.separator.opacity(0.4), lineWidth: 0.5))
    }

    private var emptyCard: some View {
        VStack(spacing: 8) {
            Image(systemName: "text.magnifyingglass")
                .font(.system(size: 28))
                .foregroundStyle(Theme.tertiary)
            Text("没有找到「\(query)」")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.secondary)
            Text("换个关键词试试，例如：投屏、胎压、充电、NFC、缓存。")
                .font(.system(size: 12))
                .foregroundStyle(Theme.tertiary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.surface))
    }

    private func groupView(_ group: ManualGroup, sections: [ManualSection]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: group.icon)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Theme.brand)
                Text(group.title)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Theme.secondary)
                Spacer()
                Text("\(sections.count)")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(Theme.tertiary)
            }
            .padding(.horizontal, 4)
            VStack(spacing: 8) {
                ForEach(sections) { section in
                    sectionCard(section)
                }
            }
        }
    }

    private func sectionCard(_ section: ManualSection) -> some View {
        let isOpen = expanded.contains(section.id) || !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                guard query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                withAnimation(Motion.spring) {
                    if expanded.contains(section.id) { expanded.remove(section.id) }
                    else { expanded.insert(section.id) }
                }
            } label: {
                HStack(spacing: 11) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(Theme.brand.opacity(0.10))
                            .frame(width: 38, height: 38)
                        Image(systemName: section.icon)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.brand)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(section.title)
                            .font(.system(size: 14.5, weight: .bold))
                            .foregroundStyle(Theme.label)
                        Text(section.summary)
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Theme.tertiary)
                        .rotationEffect(.degrees(isOpen ? 180 : 0))
                }
                .padding(12)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableStyle(scale: 0.995, brightness: 0))

            if isOpen {
                VStack(alignment: .leading, spacing: 8) {
                    HairLine()
                    ForEach(Array(section.steps.enumerated()), id: \.offset) { index, step in
                        HStack(alignment: .top, spacing: 9) {
                            Text("\(index + 1)")
                                .font(.system(size: 10.5, weight: .heavy, design: .rounded))
                                .foregroundStyle(.white)
                                .frame(width: 20, height: 20)
                                .background(Circle().fill(Theme.brand))
                            Text(step)
                                .font(.system(size: 12.5))
                                .foregroundStyle(Theme.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 14)
            }
        }
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.separator.opacity(0.4), lineWidth: 0.5))
    }

    private var footerCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("说明书维护规则")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(Theme.label)
            Text("每次版本新增或调整功能时，同步更新本页「本版更新」与对应功能步骤，并在「我的 → 请我喝杯咖啡」上方保持使用说明书入口。")
                .font(.system(size: 11.5))
                .foregroundStyle(Theme.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.surface))
    }
}

private struct ManualGroup {
    let title: String
    let icon: String
    let sections: [ManualSection]
}

private struct ManualSection: Identifiable {
    let id: String
    let icon: String
    let title: String
    let summary: String
    let steps: [String]
}

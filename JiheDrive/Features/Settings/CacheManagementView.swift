import SwiftUI

struct CacheManagementView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var categories: [StorageManager.Category] = []
    @State private var bytes: [String: Int64] = [:]
    @State private var total: Int64 = 0
    @State private var free: Int64?
    @State private var clearing: String?
    @State private var confirm: StorageManager.Category?
    @State private var toast: String?

    var body: some View {
        SheetShell(title: "存储与缓存", subtitle: "释放空间 · 不删除账号与配对资料", onClose: { dismiss() }) {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 12) {
                    summaryCard
                    ForEach(categories) { category in
                        categoryCard(category)
                    }
                    Text("清理范围仅包含可重新下载的资源、固件包与临时文件。账号登录态、车辆配对、设置、Keychain 凭据和已安装主题不会被删除。")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.tertiary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 10)
                        .padding(.top, 4)
                }
                .padding(.horizontal, Theme.page)
                .padding(.top, 10)
                .padding(.bottom, 30)
            }
            .overlay(alignment: .bottom) {
                if let toast {
                    ToastView(text: toast)
                        .padding(.bottom, 24)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
        .sheetChrome(detents: [.large])
        .onAppear { reload() }
        .confirmationDialog(
            "清理「\(confirm?.title ?? "")」？",
            isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }),
            titleVisibility: .visible
        ) {
            Button("清理", role: .destructive) {
                guard let category = confirm else { return }
                confirm = nil
                clear(category)
            }
            Button("取消", role: .cancel) { confirm = nil }
        } message: {
            Text(confirm?.warning ?? "清理后相关资源会在下次使用时重新下载。")
        }
        .animation(Motion.spring, value: toast)
    }

    private var summaryCard: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle()
                    .stroke(Theme.surfaceAlt, lineWidth: 10)
                    .frame(width: 92, height: 92)
                Circle()
                    .trim(from: 0, to: 0.72)
                    .stroke(Theme.gradBrandOrBlue, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                    .frame(width: 92, height: 92)
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 0) {
                    Text(StorageManager.format(total))
                        .font(.system(size: 17, weight: .heavy, design: .rounded))
                        .foregroundStyle(Theme.label)
                        .minimumScaleFactor(0.7)
                        .lineLimit(1)
                    Text("可清理")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(Theme.tertiary)
                }
            }
            if let free {
                Text("设备剩余可用空间 \(StorageManager.format(free))")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 18)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.separator.opacity(0.4), lineWidth: 0.5))
    }

    private func categoryCard(_ category: StorageManager.Category) -> some View {
        let value = bytes[category.id] ?? 0
        return HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Theme.brand.opacity(0.12))
                    .frame(width: 42, height: 42)
                Image(systemName: category.icon)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.brand)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(category.title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.label)
                Text(category.detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.tertiary)
                    .lineLimit(2)
                Text(StorageManager.format(value))
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundStyle(value > 0 ? Theme.brand : Theme.tertiary)
                    .padding(.top, 1)
            }
            Spacer(minLength: 4)
            Button {
                confirm = category
            } label: {
                if clearing == category.id {
                    ProgressView().scaleEffect(0.8).frame(width: 54, height: 32)
                } else {
                    Text(value > 0 ? "清理" : "已空")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(value > 0 ? Theme.red : Theme.tertiary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(value > 0 ? Theme.red.opacity(0.10) : Theme.surfaceAlt))
                }
            }
            .buttonStyle(PressableStyle(scale: 0.94, brightness: 0))
            .disabled(value <= 0 || clearing != nil)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.separator.opacity(0.4), lineWidth: 0.5))
    }

    private func reload() {
        let list = StorageManager.categories
        categories = list
        var map: [String: Int64] = [:]
        for c in list { map[c.id] = c.bytes() }
        bytes = map
        total = map.values.reduce(0, +)
        free = StorageManager.freeBytes()
    }

    private func clear(_ category: StorageManager.Category) {
        clearing = category.id
        let before = bytes[category.id] ?? 0
        let message = "已清理 \(category.title) · 释放 \(StorageManager.format(before))"
        DispatchQueue.global(qos: .userInitiated).async {
            StorageManager.clear(category)
            DispatchQueue.main.async {
                clearing = nil
                reload()
                toast = message
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
                    if toast == message { toast = nil }
                }
            }
        }
    }
}

private extension Theme {
    static var gradBrandOrBlue: LinearGradient {
        LinearGradient(colors: [brand, Color(hex: 0x4B5BFF)], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

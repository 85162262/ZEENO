import SwiftUI
import UserNotifications

struct EventCenterView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var service = EventReminderService.shared
    @State private var confirmClear = false
    @State private var filter: Int = -1 // -1 all, 1 warn+, 2 critical

    var body: some View {
        SheetShell(title: "事件提醒", subtitle: "胎压 · 充电 · 电量 · 账号", onClose: { dismiss() }) {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 12) {
                    notifyCard
                    filterBar
                    if filtered.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "bell.slash")
                                .font(.system(size: 30, weight: .light))
                                .foregroundStyle(Theme.tertiary)
                            Text("还没有事件记录")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Theme.label)
                            Text("当胎压低于阈值、充电完成、电量偏低或登录过期时会记录在这里。")
                                .font(.system(size: 11.5))
                                .foregroundStyle(Theme.tertiary)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 16)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 42)
                        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.surface))
                    } else {
                        ForEach(filtered) { event in
                            eventCard(event)
                        }
                    }
                    if !service.events.isEmpty {
                        Button(role: .destructive) {
                            confirmClear = true
                        } label: {
                            Text("清空全部事件记录")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Theme.red)
                                .frame(maxWidth: .infinity)
                                .frame(height: 42)
                        }
                        .buttonStyle(PressableStyle(scale: 0.98, brightness: 0))
                    }
                }
                .padding(.horizontal, Theme.page)
                .padding(.top, 10)
                .padding(.bottom, 30)
            }
        }
        .sheetChrome(detents: [.large])
        .confirmationDialog("清空全部事件记录？", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("清空", role: .destructive) { service.clearAll() }
            Button("取消", role: .cancel) {}
        }
        .onAppear { service.refreshAuthorization() }
    }

    private var filtered: [EventReminderService.Event] {
        guard filter >= 0 else { return service.events }
        return service.events.filter { $0.level >= filter }
    }

    private var notifyCard: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill((service.notifyEnabled ? Theme.brand : Theme.secondary).opacity(0.12))
                    .frame(width: 42, height: 42)
                Image(systemName: service.notifyEnabled ? "bell.badge.fill" : "bell.slash.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(service.notifyEnabled ? Theme.brand : Theme.secondary)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("事件推送通知")
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(Theme.label)
                Text(service.authorized ? "已授权系统通知 · 同一事件 24 小时去重" : "需要允许系统通知才能弹出提醒")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.tertiary)
            }
            Spacer(minLength: 4)
            Toggle("", isOn: $service.notifyEnabled)
                .labelsHidden()
                .tint(Theme.brand)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.separator.opacity(0.4), lineWidth: 0.5))
    }

    private var filterBar: some View {
        HStack(spacing: 8) {
            filterChip("全部 \(service.events.count)", id: -1)
            filterChip("警告 \(service.events.filter { $0.level == 1 }.count)", id: 1)
            filterChip("严重 \(service.events.filter { $0.level >= 2 }.count)", id: 2)
            Spacer()
            Button {
                service.sendTest()
            } label: {
                Label("测试", systemImage: "paperplane.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.brand)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Theme.brand.opacity(0.10)))
            }
            .buttonStyle(PressableStyle(scale: 0.94, brightness: 0))
        }
    }

    private func filterChip(_ title: String, id: Int) -> some View {
        let on = filter == id
        return Button {
            withAnimation(Motion.quick) { filter = id }
        } label: {
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(on ? .white : Theme.secondary)
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(Capsule().fill(on ? Theme.brand : Theme.surfaceAlt))
        }
        .buttonStyle(PressableStyle(scale: 0.95, brightness: 0))
    }

    private func eventCard(_ event: EventReminderService.Event) -> some View {
        let tint: Color = event.level >= 2 ? Theme.red : event.level == 1 ? Theme.orange : Theme.brand
        return HStack(alignment: .top, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(tint.opacity(0.13))
                    .frame(width: 38, height: 38)
                Image(systemName: event.kind.icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(tint)
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(event.title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.label)
                    Spacer(minLength: 4)
                    Text(Self.formatter.string(from: event.date))
                        .font(.system(size: 10.5, design: .rounded))
                        .foregroundStyle(Theme.tertiary)
                }
                Text(event.detail)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button {
                service.delete(event)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Theme.tertiary)
                    .padding(5)
                    .background(Circle().fill(Theme.surfaceAlt))
            }
            .buttonStyle(PressableStyle(scale: 0.9, brightness: 0))
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.separator.opacity(0.4), lineWidth: 0.5))
    }

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        return f
    }()
}

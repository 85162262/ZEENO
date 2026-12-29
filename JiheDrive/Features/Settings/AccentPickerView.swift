import SwiftUI

struct AccentPickerView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = AccentStore.shared
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        SheetShell(title: "主题色", subtitle: "只改变主强调色，不影响告警语义色", onClose: { dismiss() }) {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 12) {
                    previewCard
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        ForEach(ThemeAccent.allCases) { accent in
                            accentCard(accent)
                        }
                    }
                    Text("切换后首页、电池、充电、设置、小组件控制条等使用主强调色的控件会立即生效；红/橙/绿仍保留给告警与状态。")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.tertiary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 8)
                }
                .padding(.horizontal, Theme.page)
                .padding(.top, 10)
                .padding(.bottom, 30)
            }
        }
        .sheetChrome(detents: [.large])
    }

    private var previewCard: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(store.accent.color(for: scheme).opacity(0.16)).frame(width: 54, height: 54)
                Image(systemName: "bolt.car.fill")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(store.accent.color(for: scheme))
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(store.accent.title)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Theme.label)
                Text("当前主强调色")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.tertiary)
            }
            Spacer()
            Text("已选")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Capsule().fill(store.accent.color(for: scheme)))
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.separator.opacity(0.4), lineWidth: 0.5))
    }

    private func accentCard(_ accent: ThemeAccent) -> some View {
        let on = store.accent == accent
        let tint = accent.color(for: scheme)
        return Button {
            withAnimation(Motion.spring) { store.accent = accent }
        } label: {
            HStack(spacing: 10) {
                Circle()
                    .fill(LinearGradient(colors: [tint, tint.opacity(0.55)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 30, height: 30)
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.65), lineWidth: 1.5))
                Text(accent.title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(Theme.label)
                Spacer(minLength: 0)
                if on {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(tint)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 52)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(on ? tint.opacity(0.09) : Theme.surface))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(on ? tint.opacity(0.55) : Theme.separator.opacity(0.4), lineWidth: on ? 1.2 : 0.5))
        }
        .buttonStyle(PressableStyle(scale: 0.97, brightness: 0))
    }
}

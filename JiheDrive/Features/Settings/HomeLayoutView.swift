import SwiftUI

struct HomeLayoutView: View {
    @ObservedObject private var store = HomeLayoutStore.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SheetShell(title: "首页布局", subtitle: "拖动排序 · 左滑隐藏 · 改动立即生效", onClose: { dismiss() }) {
            List {
                Section {
                    ForEach(store.rows) { row in
                        rowView(row)
                            .listRowBackground(Theme.surface)
                    }
                    .onMove(perform: store.move)
                } header: {
                    Text("卡片顺序")
                } footer: {
                    Text("右上角「编辑」可拖动排序；左滑隐藏或显示。隐藏后随时可以在这里恢复。")
                }

                Section {
                    Button {
                        withAnimation(Motion.spring) { store.reset() }
                    } label: {
                        HStack {
                            Image(systemName: "arrow.counterclockwise")
                            Text("恢复默认布局")
                        }
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.brand)
                        .frame(maxWidth: .infinity, alignment: .center)
                    }
                    .listRowBackground(Theme.surface)
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Theme.groupedBackground)
            .environment(\.editMode, .constant(.active))
        }
        .sheetChrome()
    }

    private func rowView(_ row: HomeLayoutStore.Row) -> some View {
        HStack(spacing: 12) {
            Image(systemName: row.icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.brand)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.brand.opacity(0.10)))
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.label)
                Text(row.subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.tertiary)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 3)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(store.hidden.contains(row) ? "显示" : "隐藏") {
                withAnimation(Motion.spring) {
                    store.setHidden(row, !store.hidden.contains(row))
                }
            }
            .tint(store.hidden.contains(row) ? Theme.green : Theme.orange)
        }
        .opacity(store.hidden.contains(row) ? 0.48 : 1)
    }
}

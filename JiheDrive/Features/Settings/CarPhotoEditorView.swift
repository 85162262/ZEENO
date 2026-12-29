import PhotosUI
import SwiftUI
import UIKit

struct CarPhotoEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var pickerItem: PhotosPickerItem?
    @State private var original: UIImage?
    @State private var resultImage: UIImage?
    @State private var isCutting = false
    @State private var usedSystemCutout = true
    @State private var pickedTransparent = false
    @State private var toast: String?

    var body: some View {
        SheetShell(title: "自定义车图", subtitle: "抠图后作为首页车辆卡片背景", onClose: { dismiss() }) {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 12) {
                    previewCard
                    if resultImage != nil {
                        actionRow(title: "重新自动抠图", icon: "wand.and.stars", tint: Theme.brand) {
                            cutout()
                        }
                    }
                    PhotosPicker(selection: $pickerItem, matching: .images, photoLibrary: .shared()) {
                        HStack(spacing: 10) {
                            Image(systemName: "photo.on.rectangle.angled")
                                .font(.system(size: 15, weight: .semibold))
                            Text(original == nil ? "从相册选择车图" : "重新选择车图")
                                .font(.system(size: 15, weight: .semibold))
                        }
                        .foregroundStyle(Theme.brand)
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.brand.opacity(0.10)))
                    }
                    .buttonStyle(PressableStyle(scale: 0.985, brightness: 0))
                    .onChange(of: pickerItem) { item in
                        guard let item else { return }
                        Task { await loadPicked(item) }
                    }

                    if resultImage != nil {
                        Button {
                            save()
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "checkmark.circle.fill")
                                Text("保存为首页车图")
                            }
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 52)
                            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.brand))
                        }
                        .buttonStyle(PressableStyle(scale: 0.98, brightness: 0))
                    }

                    if CarPhotoStore.hasPhoto() {
                        Button(role: .destructive) {
                            CarPhotoStore.clear()
                            resultImage = nil
                            original = nil
                            toast = "已恢复默认车图"
                        } label: {
                            Text("恢复默认车图")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Theme.red)
                                .frame(maxWidth: .infinity)
                                .frame(height: 44)
                        }
                        .buttonStyle(PressableStyle(scale: 0.98, brightness: 0))
                    }

                    Text("优先使用 iOS 17 的系统抠图能力自动去除背景；复杂背景可换一张主体清晰、纯色背景的照片。低版本系统或抠图失败时保留原图。")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.tertiary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 8)
                }
                .padding(.horizontal, Theme.page)
                .padding(.top, 10)
                .padding(.bottom, 30)
            }
            .overlay(alignment: .bottom) {
                if let toast {
                    ToastView(text: toast).padding(.bottom, 24)
                }
            }
        }
        .sheetChrome(detents: [.large])
        .onAppear {
            if resultImage == nil, let saved = CarPhotoStore.load() {
                resultImage = saved
                original = saved
            }
        }
        .animation(Motion.spring, value: resultImage != nil)
    }

    private var previewCard: some View {
        ZStack {
            CheckerboardBackground()
            if let img = resultImage ?? original {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFit()
                    .padding(12)
                    .shadow(color: .black.opacity(0.18), radius: 12, y: 6)
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "car.side.fill")
                        .font(.system(size: 44, weight: .light))
                        .foregroundStyle(Theme.tertiary)
                    Text("选择一张车图开始")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.secondary)
                }
            }
            if isCutting {
                ZStack {
                    Color.black.opacity(0.35)
                    VStack(spacing: 8) {
                        ProgressView().tint(.white)
                        Text("正在自动抠图…")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
        }
        .frame(height: 230)
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.separator.opacity(0.5), lineWidth: 0.6))
    }

    private func actionRow(title: String, icon: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(tint)
                Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.label)
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.tertiary)
            }
            .padding(.horizontal, 14)
            .frame(height: 50)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.surface))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.separator.opacity(0.4), lineWidth: 0.5))
        }
        .buttonStyle(PressableStyle(scale: 0.985, brightness: 0))
        .disabled(isCutting)
    }

    private func loadPicked(_ item: PhotosPickerItem) async {
        do {
            let data = try await item.loadTransferable(type: Data.self)
            guard let data, let image = UIImage(data: data) else { return }
            await MainActor.run {
                original = image
                resultImage = image
                usedSystemCutout = false
                cutout()
            }
        } catch {
            await MainActor.run { toast = "读取照片失败" }
        }
    }

    private func cutout() {
        guard let source = original else { return }
        isCutting = true
        Task {
            let cut = await CarPhotoStore.cutout(source)
            await MainActor.run {
                resultImage = cut.image
                usedSystemCutout = cut.usedSystemCutout
                isCutting = false
                if !cut.usedSystemCutout {
                    toast = "系统抠图未成功，已保留原图"
                }
            }
        }
    }

    private func save() {
        guard let resultImage else { return }
        if CarPhotoStore.save(resultImage) {
            NotificationCenter.default.post(name: .zeenoCarPhotoChanged, object: nil)
            toast = usedSystemCutout ? "车图已保存，首页生效" : "已保存（原图未抠图）"
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { dismiss() }
        } else {
            toast = "保存失败，请重试"
        }
    }
}

extension Notification.Name {
    static let zeenoCarPhotoChanged = Notification.Name("zeeno.carPhoto.changed")
}

private struct CheckerboardBackground: View {
    var body: some View {
        Canvas { context, size in
            let cell: CGFloat = 14
            let cols = Int(ceil(size.width / cell))
            let rows = Int(ceil(size.height / cell))
            for r in 0..<rows {
                for c in 0..<cols {
                    let color: Color = (r + c) % 2 == 0 ? Color(uiColor: .systemGray5) : Color(uiColor: .systemGray6)
                    context.fill(Path(CGRect(x: CGFloat(c) * cell, y: CGFloat(r) * cell, width: cell, height: cell)), with: .color(color))
                }
            }
        }
    }
}

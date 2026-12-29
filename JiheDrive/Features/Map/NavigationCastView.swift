import MapKit
import SwiftUI

/// 导航投屏：MapKit 规划路线，通过现有投屏通道把路线 HUD 推到车机屏幕。
struct NavigationCastView: View {
    let vehicle: Vehicle
    @Environment(\.dismiss) private var dismiss
    @State private var destination = ""
    @State private var searching = false
    @State private var route: MKRoute?
    @State private var destinationTitle = ""
    @State private var destinationCoordinate: CLLocationCoordinate2D?
    @State private var previewRegion = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 28.2282, longitude: 112.9388),
        span: MKCoordinateSpan(latitudeDelta: 0.05, longitudeDelta: 0.05)
    )
    @State private var casting = false
    @State private var errorText: String?
    @State private var activeSince: Date?

    private var sourceCoordinate: CLLocationCoordinate2D? {
        guard let c = vehicle.coordinate else { return nil }
        return CLLocationCoordinate2D(latitude: c.latitude, longitude: c.longitude)
    }

    var body: some View {
        SheetShell(title: "导航投屏", subtitle: "系统地图路线 · 投到车机 1024×600", onClose: { dismiss() }) {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 12) {
                    if let errorText {
                        SoftBanner(text: errorText, icon: "exclamationmark.triangle.fill", tone: Theme.orange)
                    }
                    inputCard
                    previewCard
                    if let route {
                        routeCard(route)
                        startButton
                    }
                    tipsCard
                }
                .padding(.horizontal, Theme.page)
                .padding(.top, 10)
                .padding(.bottom, 30)
            }
        }
        .sheetChrome(detents: [.large])
        .onAppear {
            if destination.isEmpty { destination = "长沙五一广场" }
            if let c = sourceCoordinate {
                previewRegion = MKCoordinateRegion(center: c, span: MKCoordinateSpan(latitudeDelta: 0.06, longitudeDelta: 0.06))
            }
            casting = NavigationCastHost.shared.isActive
        }
        .onDisappear {
            // 离开页面不强制停止投屏，方便锁屏/开车继续看；由用户手动停止。
        }
    }

    private var inputCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "location.north.line.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.brand)
                Text("目的地")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(Theme.label)
                Spacer()
                if let sourceCoordinate {
                    Text(String(format: "起点 %.5f, %.5f", sourceCoordinate.latitude, sourceCoordinate.longitude))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(Theme.tertiary)
                        .lineLimit(1)
                }
            }
            HStack(spacing: 8) {
                TextField("输入目的地、地标或地址", text: $destination)
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.label)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .onSubmit { Task { await planRoute() } }
                    .padding(.horizontal, 12)
                    .frame(height: 44)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.surfaceAlt))
                Button {
                    Task { await planRoute() }
                } label: {
                    if searching {
                        ProgressView().tint(.white).frame(width: 44, height: 44)
                    } else {
                        Image(systemName: "arrow.triangle.turn.up.right.diamond.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                    }
                }
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.brand))
                .buttonStyle(PressableStyle(scale: 0.95, brightness: 0))
                .disabled(searching || destination.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            HStack(spacing: 7) {
                quickChip("车辆位置") {
                    if let coord = sourceCoordinate {
                        destination = vehicle.address ?? vehicle.name
                        destinationTitle = vehicle.name
                        destinationCoordinate = coord
                        previewRegion = MKCoordinateRegion(center: coord, span: MKCoordinateSpan(latitudeDelta: 0.02, longitudeDelta: 0.02))
                        Task { await planRoute(direct: coord) }
                    }
                }
                quickChip("附近充电站") {
                    destination = "充电站"
                    Task { await planRoute() }
                }
                Spacer()
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.separator.opacity(0.4), lineWidth: 0.5))
    }

    private func quickChip(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Theme.brand)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Capsule().fill(Theme.brand.opacity(0.10)))
        }
        .buttonStyle(PressableStyle(scale: 0.95, brightness: 0))
    }

    private var previewCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("路线预览")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Theme.label)
                Spacer()
                if casting, let since = activeSince {
                    HStack(spacing: 5) {
                        Circle().fill(Theme.green).frame(width: 6, height: 6)
                        Text("投屏中 · \(Self.elapsed(since))")
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundStyle(Theme.green)
                    }
                }
            }
            Map(coordinateRegion: $previewRegion, interactionModes: [.pan, .zoom], annotationItems: annotationItems) { item in
                MapAnnotation(coordinate: item.coordinate) {
                    Image(systemName: item.icon)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(7)
                        .background(Circle().fill(item.color))
                        .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
                }
            }
            .frame(height: 220)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.separator.opacity(0.4), lineWidth: 0.5))
        }
    }

    private struct PreviewPin: Identifiable {
        let id: String
        let coordinate: CLLocationCoordinate2D
        let icon: String
        let color: Color
    }

    private var annotationItems: [PreviewPin] {
        var items: [PreviewPin] = []
        if let c = sourceCoordinate {
            items.append(PreviewPin(id: "source", coordinate: c, icon: "location.fill", color: Theme.brand))
        }
        if let d = destinationCoordinate ?? routeDestinationCoordinate {
            items.append(PreviewPin(id: "dest", coordinate: d, icon: "flag.fill", color: Theme.green))
        }
        return items
    }

    private var routeDestinationCoordinate: CLLocationCoordinate2D? { nil }

    private func routeCard(_ route: MKRoute) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Theme.green.opacity(0.12))
                        .frame(width: 42, height: 42)
                    Image(systemName: "car.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Theme.green)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(destinationTitle.isEmpty ? "已规划路线" : destinationTitle)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(Theme.label)
                        .lineLimit(1)
                    Text("\(Self.distance(route.distance)) · 约 \(Self.duration(route.expectedTravelTime))")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.secondary)
                }
                Spacer()
            }
            if let step = route.steps.first {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.up.right.circle.fill")
                        .foregroundStyle(Theme.brand)
                    Text(step.instructions.isEmpty ? "沿路线继续行驶" : step.instructions)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Theme.secondary)
                        .lineLimit(2)
                }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.separator.opacity(0.4), lineWidth: 0.5))
    }

    private var startButton: some View {
        VStack(spacing: 8) {
            Button {
                if casting {
                    NavigationCastHost.shared.stop()
                    casting = false
                    activeSince = nil
                } else if let route {
                    NavigationCastHost.shared.start(route: route, destinationName: destinationTitle.isEmpty ? destination : destinationTitle)
                    casting = true
                    activeSince = Date()
                }
            } label: {
                Label(casting ? "停止导航投屏" : "开始投屏到车机", systemImage: casting ? "stop.circle.fill" : "airplayvideo.circle.fill")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(RoundedRectangle(cornerRadius: 15, style: .continuous).fill(casting ? Theme.orange : Theme.brand))
            }
            .buttonStyle(PressableStyle(scale: 0.98, brightness: 0))
            Text("需要先在首页启动投屏或 CarPlay；路线画面强制刷新约 1.2 秒一次，离开页面不会自动停止。")
                .font(.system(size: 11))
                .foregroundStyle(Theme.tertiary)
                .multilineTextAlignment(.center)
        }
    }

    private var tipsCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("· 使用系统 MapKit 规划路线，不依赖高德 SDK 与额外密钥。")
            Text("· 投屏画面显示目的地、当前指引、剩余里程与预计时间。")
            Text("· 导航数据与地图版权归 Apple 地图所有，仅作投屏辅助。")
        }
        .font(.system(size: 11.5))
        .foregroundStyle(Theme.secondary)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.surface))
    }

    private func planRoute(direct coordinate: CLLocationCoordinate2D? = nil) async {
        let keyword = destination.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty || coordinate != nil else { return }
        await MainActor.run { searching = true; errorText = nil }
        defer { Task { @MainActor in searching = false } }

        let sourceCoord = sourceCoordinate ?? CLLocationCoordinate2D(latitude: 28.2282, longitude: 112.9388)
        let sourceItem = MKMapItem(placemark: MKPlacemark(coordinate: sourceCoord))
        let destItem: MKMapItem
        if let coordinate {
            destItem = MKMapItem(placemark: MKPlacemark(coordinate: coordinate))
            await MainActor.run { destinationCoordinate = coordinate }
        } else {
            let region = MKCoordinateRegion(center: sourceCoord, span: MKCoordinateSpan(latitudeDelta: 0.5, longitudeDelta: 0.5))
            let request = MKLocalSearch.Request()
            request.naturalLanguageQuery = keyword
            request.region = region
            do {
                let result = try await MKLocalSearch(request: request).start()
                guard let first = result.mapItems.first else {
                    await MainActor.run { errorText = "没有找到「\(keyword)」，换个关键词试试" }
                    return
                }
                destItem = first
                await MainActor.run {
                    destinationTitle = first.name ?? keyword
                    destinationCoordinate = first.placemark.coordinate
                }
            } catch {
                await MainActor.run { errorText = "地点搜索失败：\(error.localizedDescription)" }
                return
            }
        }
        let request = MKDirections.Request()
        request.source = sourceItem
        request.destination = destItem
        request.transportType = .automobile
        request.requestsAlternateRoutes = false
        do {
            let response = try await MKDirections(request: request).calculate()
            guard let route = response.routes.first else {
                await MainActor.run { errorText = "没有可用的驾车路线" }
                return
            }
            await MainActor.run {
                self.route = route
                if destinationTitle.isEmpty { destinationTitle = destItem.name ?? keyword }
                if destinationCoordinate == nil { destinationCoordinate = destItem.placemark.coordinate }
                if let dest = destinationCoordinate {
                    let rect = route.polyline.boundingMapRect
                    let center = MKMapPoint(x: rect.midX, y: rect.midY).coordinate
                    previewRegion = MKCoordinateRegion(center: center,
                        span: MKCoordinateSpan(latitudeDelta: max(0.015, rect.size.height / 111000 * 1.5),
                                               longitudeDelta: max(0.015, rect.size.width / 111000 * 1.5)))
                }
            }
        } catch {
            await MainActor.run { errorText = "路线规划失败：\(error.localizedDescription)" }
        }
    }

    private static func distance(_ meters: Double) -> String {
        meters >= 1000 ? String(format: "%.1f km", meters / 1000) : String(format: "%.0f m", meters)
    }

    private static func duration(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        let h = total / 3600, m = (total % 3600) / 60
        return h > 0 ? "\(h) 小时 \(m) 分" : "\(max(1, m)) 分钟"
    }

    private static func elapsed(_ since: Date) -> String {
        let total = Int(Date().timeIntervalSince(since))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}

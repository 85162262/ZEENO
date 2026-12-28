import Foundation
import UIKit

/// 分享链接 / 坐标解析器：支持识别高德/百度/苹果地图链接或纯文本 `lat,lng`，
/// 一键唤起高德导航或 Apple 地图开始骑行导航。
struct ResolvedDestination: Identifiable, Equatable {
    let id = UUID()
    let name: String
    let latitude: Double
    let longitude: Double
    let rawInput: String
}

enum SharedDestinationResolver {
    static func parse(from rawText: String) -> ResolvedDestination? {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // 1) 尝试解析 URL 参数中的坐标（如 location=lng,lat / dlat=&dlon= / ll=lat,lng）
        if let urlRange = trimmed.range(of: #"https?://[^\s，。；]+"#, options: .regularExpression),
           let url = URL(string: String(trimmed[urlRange])),
           let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let items = comps.queryItems {
            let map = Dictionary(items.compactMap { item in item.value.map { (item.name.lowercased(), $0) } }, uniquingKeysWith: { first, _ in first })
            let name = (map["name"] ?? map["dname"] ?? map["q"] ?? "分享目的地").removingPercentEncoding ?? "分享目的地"

            if let latStr = map["dlat"] ?? map["lat"],
               let lonStr = map["dlon"] ?? map["lng"] ?? map["lon"],
               let lat = Double(latStr), let lon = Double(lonStr),
               isValid(lat: lat, lon: lon) {
                return ResolvedDestination(name: name, latitude: lat, longitude: lon, rawInput: trimmed)
            }

            if let loc = map["location"] ?? map["position"] {
                let parts = loc.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }
                if parts.count == 2, let a = Double(parts[0]), let b = Double(parts[1]) {
                    // 高德常用 lng,lat；若第一个值 > 90 则是经度
                    if abs(a) > 90, isValid(lat: b, lon: a) {
                        return ResolvedDestination(name: name, latitude: b, longitude: a, rawInput: trimmed)
                    } else if isValid(lat: a, lon: b) {
                        return ResolvedDestination(name: name, latitude: a, longitude: b, rawInput: trimmed)
                    }
                }
            }

            if let ll = map["ll"] {
                let parts = ll.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }
                if parts.count == 2, let lat = Double(parts[0]), let lon = Double(parts[1]), isValid(lat: lat, lon: lon) {
                    return ResolvedDestination(name: name, latitude: lat, longitude: lon, rawInput: trimmed)
                }
            }
        }

        // 2) 直接匹配文本中的坐标对 `lat,lng` 或 `lng,lat`
        let pattern = #"(-?\d{1,3}\.\d{3,})\s*[,，]\s*(-?\d{1,3}\.\d{3,})"#
        if let regex = try? NSRegularExpression(pattern: pattern),
           let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
           let r1 = Range(match.range(at: 1), in: trimmed),
           let r2 = Range(match.range(at: 2), in: trimmed),
           let a = Double(trimmed[r1]),
           let b = Double(trimmed[r2]) {
            if abs(a) > 90, isValid(lat: b, lon: a) {
                return ResolvedDestination(name: "坐标目的地", latitude: b, longitude: a, rawInput: trimmed)
            } else if isValid(lat: a, lon: b) {
                return ResolvedDestination(name: "坐标目的地", latitude: a, longitude: b, rawInput: trimmed)
            }
        }

        return nil
    }

    @MainActor
    static func launchAmapNavigation(to dest: ResolvedDestination) {
        let encodedName = dest.name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "目的地"
        let amapStr = "iosamap://navi?sourceApplication=ZEENO&poiname=\(encodedName)&lat=\(dest.latitude)&lon=\(dest.longitude)&dev=0&style=2"
        if let amapURL = URL(string: amapStr), UIApplication.shared.canOpenURL(amapURL) {
            UIApplication.shared.open(amapURL)
            return
        }
        // 未安装高德时回退到 Apple 地图
        if let appleURL = URL(string: "http://maps.apple.com/?daddr=\(dest.latitude),\(dest.longitude)&q=\(encodedName)") {
            UIApplication.shared.open(appleURL)
        }
    }

    private static func isValid(lat: Double, lon: Double) -> Bool {
        lat >= -90 && lat <= 90 && lon >= -180 && lon <= 180
    }
}

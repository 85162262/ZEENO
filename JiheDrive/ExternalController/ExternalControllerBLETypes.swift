// Copyright (c) 2026 Fancy (zyfzsi) <https://github.com/zyfzsi/NinebotDash>
// SPDX-License-Identifier: GPL-3.0-only

import Foundation

public enum NinebotNUSConstants {
    public static let serviceUUID = "6E400001-B5A3-F393-E0A9-E50E24DCCA9E"
    public static let writeCharacteristicUUID = "6E400002-B5A3-F393-E0A9-E50E24DCCA9E"
    public static let notifyCharacteristicUUID = "6E400003-B5A3-F393-E0A9-E50E24DCCA9E"
}

public enum BLEAdapterState: String, Sendable, Equatable {
    case unknown
    case poweredOn
    case poweredOff
    case unauthorized
    case unsupported
}

public struct BLEDiscoveredDevice: Identifiable, Sendable, Equatable {
    public enum NameSource: Int, Sendable {
        case placeholder, cached, advertised
    }

    public let id: String
    public let name: String
    public let rssi: Int
    public let advertisesNUS: Bool
    public let advertisedServiceUUIDs: [String]
    public let manufacturerIDs: [UInt16]
    public let manufacturerDataHex: String?
    public let isConnectable: Bool
    public let nameSource: NameSource

    public init(
        id: String,
        name: String,
        rssi: Int,
        advertisesNUS: Bool,
        advertisedServiceUUIDs: [String] = [],
        manufacturerIDs: [UInt16] = [],
        manufacturerDataHex: String? = nil,
        isConnectable: Bool = true,
        nameSource: NameSource = .advertised
    ) {
        self.id = id
        self.name = name
        self.rssi = rssi
        self.advertisesNUS = advertisesNUS
        self.advertisedServiceUUIDs = advertisedServiceUUIDs
        self.manufacturerIDs = manufacturerIDs
        let trimmedMfg = manufacturerDataHex?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        self.manufacturerDataHex = (trimmedMfg?.isEmpty == false) ? trimmedMfg : nil
        self.isConnectable = isConnectable
        self.nameSource = nameSource
    }

    private static let nonNinebot14CharPrefixes: [String] = [
        "BLUETOOTH",
        "JKBMS", "JIKONG",
        "JBDBMS", "JIABAIDA", "XIAOXIANG",
        "ANTBMS", "ANTBLE",
        "DALY", "100BALANCE",
        "TIANPWR",
        "YYBMS", "YANYANG", "YYBCU", "HELTEC",
        "FARDRIVER", "LINGBO", "LBMC",
        "APTA8", "APTAUSI", "APTNEO",
        "AUSI", "SUNIU",
        "VITMC", "BLEVIT", "YANXIN"
    ]

    public var looksLikeNinebotSN: Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count == 14 else { return false }
        var hasUpperLetter = false
        var hasDigit = false
        for scalar in trimmed.unicodeScalars {
            let v = scalar.value
            if v >= 65 && v <= 90 {
                hasUpperLetter = true
            } else if v >= 48 && v <= 57 {
                hasDigit = true
            } else {
                return false
            }
        }
        guard hasUpperLetter && hasDigit else { return false }
        return !Self.nonNinebot14CharPrefixes.contains { trimmed.hasPrefix($0) }
    }

    public var isNinebotCandidate: Bool {
        if advertisesNUS { return true }
        guard looksLikeNinebotSN else { return false }
        let hasExternalControllerEvidence = advertisedServiceUUIDs.contains { raw in
            ExternalControllerRegistry.allCandidateServiceUUIDs.contains { Self.uuidMatches(raw, expected: $0) }
        } || YanxinBLEConstants.hasManufacturerSignature(manufacturerDataHex)
        return !hasExternalControllerEvidence
    }

    public static func uuidMatches(_ raw: String, expected: String) -> Bool {
        let a = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let b = expected.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if a == b { return true }
        if a.count == 4 && b == "0000\(a)-0000-1000-8000-00805F9B34FB" { return true }
        if b.count == 4 && a == "0000\(b)-0000-1000-8000-00805F9B34FB" { return true }
        if a.count == 36 && b.count == 36 && b.hasPrefix("FE40000") && a.prefix(9) == b.prefix(9) {
            return true
        }
        return false
    }
}

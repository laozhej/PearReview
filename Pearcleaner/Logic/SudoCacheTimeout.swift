// Personal Pear Review additions. Distributed under LICENSE.md.
// Extracted from General.swift by Alin Lupascu. Modified on 2026-12-29.

import Foundation

struct SudoCacheTimeout: Codable, Equatable {
    static let range = 1...999
    var value: Int = 5
    var unit: TimeUnit = .minutes

    var bounded: Self {
        Self(value: min(Self.range.upperBound, max(Self.range.lowerBound, value)), unit: unit)
    }

    enum TimeUnit: String, Codable, CaseIterable {
        case minutes = "Minutes"
        case hours = "Hours"
        case days = "Days"

        func displayName(for value: Int) -> String {
            switch self {
            case .minutes: return value == 1 ? String(localized: "Minute") : String(localized: "Minutes")
            case .hours: return value == 1 ? String(localized: "Hour") : String(localized: "Hours")
            case .days: return value == 1 ? String(localized: "Day") : String(localized: "Days")
            }
        }
    }

    var seconds: TimeInterval {
        // An invalid value in a legacy preference must never extend the lifetime.
        guard Self.range.contains(value) else { return 0 }
        switch unit {
        case .minutes: return TimeInterval(value * 60)
        case .hours: return TimeInterval(value * 3600)
        case .days: return TimeInterval(value * 86400)
        }
    }
}

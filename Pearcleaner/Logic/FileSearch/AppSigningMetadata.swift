// Personal Pear Review additions. Distributed under LICENSE.md.
import Foundation
import Security

/// App matching uses two fields from the same code signature. Use one
/// snapshot for both, retaining the individual reads as a fallback.
struct AppSigningMetadata {
    let entitlements: [String: Any]?
    let teamIdentifier: String?

    /// A binary bundled with an app, such as CrashReporter, is not an
    /// entitlement and does not establish ownership of a shared folder.
    var declaredGroups: [String] {
        let keys = ["com.apple.security.application-groups", "com.apple.developer.icloud-container-identifiers"]
        return keys.flatMap { entitlements?[$0] as? [String] ?? [] }
            .filter { !$0.isEmpty && !$0.contains("/") && !$0.contains("*") }
    }

    static func read(_ path: URL) -> Self {
        var reference: SecStaticCode?
        guard SecStaticCodeCreateWithPath(path as CFURL, [], &reference) == errSecSuccess,
              let code = reference else {
            return Self(entitlements: nil, teamIdentifier: nil)
        }
        return load { flags in
            var info: CFDictionary?
            guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: flags), &info) == errSecSuccess
            else { return nil }
            return info as? [String: Any]
        }
    }

    static func load(using read: (UInt32) -> [String: Any]?) -> Self {
        let combined = read(kSecCSRequirementInformation | kSecCSSigningInformation)
        let requirements = combined ?? read(kSecCSRequirementInformation)
        let signing = combined ?? read(kSecCSSigningInformation)
        return Self(entitlements: requirements?[kSecCodeInfoEntitlementsDict as String] as? [String: Any],
                    teamIdentifier: signing?[kSecCodeInfoTeamIdentifier as String] as? String)
    }
}

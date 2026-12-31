// Modified for the personal Pear Review build on 2026-12-29.
// Personal Pear Review additions. Distributed under LICENSE.md.
import Darwin
import Foundation
import Security

/// Read-only metadata for the Homebrew browser. No command or network fallback.
struct HomebrewCatalog: Sendable {
    struct Entry: Sendable {
        let name: String
        let displayName: String?
        let description: String?
        let version: String?
        let bundleVersion: String?
    }

    enum CatalogError: Error { case invalidFormat, invalidSignature, wrongPlatform }

    let tag: String?

    init(majorVersion: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion, isArm: Bool) {
        let releases = [13: "ventura", 14: "sonoma", 15: "sequoia", 26: "tahoe", 27: "golden_gate"]
        tag = releases[majorVersion].map { isArm ? "arm64_" + $0 : $0 }
    }

    // Homebrew uses the unprefixed macOS name specifically for Intel.
    // Merge the whole override to keep bundle builds and versions together.
    func resolved(_ package: [String: Any]) -> [String: Any] {
        guard let tag, let variants = package["variations"] as? [String: Any],
              let variant = variants[tag] as? [String: Any] else { return package }
        return package.merging(variant) { _, replacement in replacement }
    }

    static func formulaVersion(_ stable: String?, revision: Int?) -> String? {
        guard let stable, let revision, revision > 0 else { return stable }
        return "\(stable)_\(revision)"
    }

    // Catalog IDs become package arguments. Only explicit tap selections
    // outside the core catalog may use the owner/tap/package form.
    static func validName(_ name: String, allowTap: Bool = false) -> Bool {
        let parts = name.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 1 || (allowTap && parts.count == 3) else { return false }
        return parts.allSatisfy { part in
            guard let first = part.first, first.isLetter || first.isNumber, part.utf8.count <= 255,
                  !part.hasSuffix(".rb"), !part.contains("..") else { return false }
            return part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_.+@".contains($0)) }
        }
    }

    func load(apiDirectory: URL, publicKey: URL) throws -> (formulae: [Entry], casks: [Entry]) {
        let verifier = try HomebrewSignature(publicKey: publicKey)
        if let tag {
            let file = apiDirectory.appendingPathComponent("internal/packages.\(tag).jws.json")
            if FileManager.default.fileExists(atPath: file.path) {
                let payload = try verifier.payload(file, allowSidecar: true)
                let data = try JSONDecoder().decode(Packages.self, from: payload)
                guard data.metadata.bottle_tag == tag else { throw CatalogError.wrongPlatform }
                let formulae = data.formulae.compactMap { name, row -> Entry? in
                    guard Self.validName(name) else { return nil }
                    return Entry(name: name, displayName: nil, description: row.desc,
                                 version: Self.formulaVersion(row.stable_version, revision: row.revision),
                                 bundleVersion: nil)
                }
                let casks = data.casks.compactMap { name, row -> Entry? in
                    guard Self.validName(name) else { return nil }
                    return Entry(name: name, displayName: row.names?.first, description: row.desc,
                                 version: row.version, bundleVersion: row.bundle_version)
                }
                guard !formulae.isEmpty, !casks.isEmpty else { throw CatalogError.invalidFormat }
                return (formulae, casks)
            }
        }

        // Older releases cache one architecture-independent, signed array per kind.
        func legacy(_ name: String, cask: Bool) throws -> [Entry] {
            let bytes = try verifier.payload(apiDirectory.appendingPathComponent(name))
            guard let rows = try JSONSerialization.jsonObject(with: bytes) as? [[String: Any]] else {
                throw CatalogError.invalidFormat
            }
            let entries = rows.compactMap { original -> Entry? in
                guard let token = original[cask ? "token" : "name"] as? String,
                      Self.validName(token) else { return nil }
                let row = resolved(original)
                let stable = (row["versions"] as? [String: Any])?["stable"] as? String
                return Entry(name: token, displayName: cask ? (row["name"] as? [String])?.first : nil,
                             description: row["desc"] as? String,
                             version: cask ? row["version"] as? String : Self.formulaVersion(stable, revision: row["revision"] as? Int),
                             bundleVersion: cask ? row["bundle_version"] as? String : nil)
            }
            guard !entries.isEmpty else { throw CatalogError.invalidFormat }
            return entries
        }
        return try (legacy("formula.jws.json", cask: false), legacy("cask.jws.json", cask: true))
    }

    // Decode only the browser fields. In particular, skip all executable recipe data.
    private struct Packages: Decodable {
        struct Metadata: Decodable { let bottle_tag: String }
        struct Formula: Decodable {
            let stable_version: String
            let revision: Int?
            let desc: String?
        }
        struct Cask: Decodable {
            let names: [String]?
            let version: String
            let desc: String?
            let bundle_version: String?
        }
        let metadata: Metadata
        let formulae: [String: Formula]
        let casks: [String: Cask]
    }
}

/// Homebrew signs the raw JSON with PS512. Trust the installed Homebrew key,
/// never a key supplied by a cache file. Verify even its pre-extracted payload.
private struct HomebrewSignature {
    private typealias Failure = HomebrewCatalog.CatalogError
    private let key: SecKey

    init(publicKey: URL) throws {
        let pem = try Self.read(publicKey, maximum: 16 * 1024)
        let body = String(decoding: pem, as: UTF8.self).split(whereSeparator: \.isNewline)
            .filter { !$0.hasPrefix("-") }.joined()
        let attributes = [kSecAttrKeyClass: kSecAttrKeyClassPublic, kSecAttrKeyType: kSecAttrKeyTypeRSA]
        guard let der = Data(base64Encoded: body),
              let key = SecKeyCreateWithData(der as CFData, attributes as CFDictionary, nil)
        else { throw Failure.invalidSignature }
        self.key = key
    }

    private struct Signature: Decodable {
        let protected: String
        let signature: String
        let header: [String: String]?
        let source_size: Int64?
        let source_mtime_ns: Int64?
    }

    private struct Envelope: Decodable {
        let payload: String
        let signatures: [Signature]
    }

    func payload(_ file: URL, allowSidecar: Bool = false) throws -> Data {
        // A stale or damaged sidecar must never mask a valid signed envelope.
        var info = stat()
        if allowSidecar, lstat(file.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
           let bytes = try? Self.read(file.appendingPathExtension("payload")),
           let end = bytes.prefix(16 * 1024).firstIndex(of: 10),
           let header = try? JSONDecoder().decode(Signature.self, from: bytes[..<end]),
           header.source_size == info.st_size, let stamp = header.source_mtime_ns,
           stamp / 1_000_000_000 == info.st_mtimespec.tv_sec,
           stamp % 1_000_000_000 == info.st_mtimespec.tv_nsec {
            let payload = bytes[(end + 1)...]
            if valid(header, payload: payload) { return payload }
        }

        let envelope = try JSONDecoder().decode(Envelope.self, from: Self.read(file))
        let payload = Data(envelope.payload.utf8)
        guard let signature = envelope.signatures.first(where: { $0.header?["kid"] == "homebrew-1" }),
              valid(signature, payload: payload) else { throw Failure.invalidSignature }
        return payload
    }

    private func valid(_ header: Signature, payload: Data) -> Bool {
        struct Protected: Decodable { let alg: String; let b64: Bool; let crit: [String]? }
        func decode(_ string: String) -> Data? {
            let base64 = string.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            return Data(base64Encoded: base64 + String(repeating: "=", count: (4 - base64.utf8.count % 4) % 4))
        }
        guard let data = decode(header.protected), let signature = decode(header.signature),
              let fields = try? JSONDecoder().decode(Protected.self, from: data),
              fields.alg == "PS512", !fields.b64, fields.crit == ["b64"] else { return false }
        var input = Data(header.protected.utf8)
        input.append(0x2e)
        input.append(payload)
        return SecKeyVerifySignature(key, .rsaSignatureMessagePSSSHA512, input as CFData, signature as CFData, nil)
    }

    private static func read(_ file: URL, maximum: Int = 128 * 1024 * 1024) throws -> Data {
        let fd = open(file.path, O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size > 0,
              info.st_size <= maximum, let data = try handle.read(upToCount: Int(info.st_size) + 1),
              data.count == info.st_size else { throw Failure.invalidFormat }
        return data
    }
}

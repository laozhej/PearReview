// Personal Pear Review additions. Distributed under LICENSE.md.
import Darwin
import Foundation

enum HomebrewCatalogTests {
    static func run() throws {
        checkPackageIdentity()
        precondition(HomebrewReceipts.latestFormulaVersion(["9.3", "10.0_2", "10.0_12", ".metadata"]) == "10.0_12")
        precondition(HomebrewReceipts.latestFormulaVersion([".git"]) == nil)
        let receipt = "/.metadata/2.0/20261227103900/Casks/example.json"
        let earlier = "/.metadata/3.0/20261005074756/Casks/example.rb"
        precondition(HomebrewReceipts.newestCaskRecord([receipt, earlier, receipt + ".bak"]) == receipt)
        precondition(HomebrewReceipts.newestCaskRecord([earlier, receipt]) == receipt)
        let arm = HomebrewCatalog(majorVersion: 27, isArm: true)
        let intel = HomebrewCatalog(majorVersion: 27, isArm: false)
        precondition(arm.tag == "arm64_golden_gate" && intel.tag == "golden_gate")
        precondition(HomebrewCatalog(majorVersion: 26, isArm: true).tag == "arm64_tahoe")
        precondition(HomebrewCatalog(majorVersion: 13, isArm: false).tag == "ventura")
        precondition(HomebrewCatalog(majorVersion: 28, isArm: true).tag == nil)
        precondition(HomebrewCatalog.validName("libc++@2"))
        precondition(HomebrewCatalog.validName("owner/tap/package", allowTap: true))
        for invalid in ["", "--force", ".", "../outside", "a/b", "x y", "x\ny", "name;arg", "a.rb", "é"] {
            precondition(!HomebrewCatalog.validName(invalid, allowTap: true))
        }

        let files = FileManager.default
        // Use the physical spelling required by O_NOFOLLOW_ANY.
        let temp = files.temporaryDirectory.path
        let base = temp.hasPrefix("/var/") || temp.hasPrefix("/tmp/") ? "/private" + temp : temp
        let root = URL(fileURLWithPath: base).appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: root) }
        let keyFile = root.appendingPathComponent("key.pem")
        try Data(publicKey.utf8).write(to: keyFile)
        func read(_ target: HomebrewCatalog) throws -> ([HomebrewCatalog.Entry], [HomebrewCatalog.Entry]) {
            try target.load(apiDirectory: root, publicKey: keyFile)
        }

        let legacy = try JSONSerialization.jsonObject(with: Data(cask.payload.utf8)) as! [[String: Any]]
        precondition(arm.resolved(legacy[0])["bundle_short_version"] as? String == "2")
        let intelOnly: [String: Any] = ["version": "1", "variations": ["golden_gate": ["version": "3"]]]
        precondition(arm.resolved(intelOnly)["version"] as? String == "1")
        try cask.write(to: root.appendingPathComponent("cask.jws.json"))
        try formula.write(to: root.appendingPathComponent("formula.jws.json"))
        let (oldFormulae, oldCasks) = try read(arm)
        precondition(oldFormulae.first?.version == "4.1_3" && oldCasks.count == 1)
        precondition(oldCasks.first?.version == "2.0" && oldCasks.first?.bundleVersion == "200")
        let (intelFormulae, intelCasks) = try read(intel)
        precondition(intelFormulae.first?.version == "4.0_2" && intelCasks.first?.bundleVersion == "300")

        let directory = root.appendingPathComponent("internal")
        try files.createDirectory(at: directory, withIntermediateDirectories: false)
        let source = directory.appendingPathComponent("packages.arm64_golden_gate.jws.json")
        let sidecar = source.appendingPathExtension("payload")
        try packages.write(to: source, sidecar: sidecar)
        let (formulae, casks) = try read(arm)
        precondition(formulae.count == 1 && formulae.first?.name == "lib@3" && formulae.first?.version == "3.4_1")
        precondition(casks.count == 1 && casks.first?.displayName == "Reader" && casks.first?.version == "2,68")
        precondition(casks.first?.description == "Read documents" && casks.first?.bundleVersion == nil)

        // Damaged optimization data falls back to the signed envelope, never another platform.
        try Data("broken".utf8).write(to: sidecar)
        let recovered = try read(arm)
        precondition(recovered.1.first?.name == "reader")
        let otherPlatform = try read(intel)
        precondition(otherPlatform.1.first?.name == "example")

        try packages.write(to: directory.appendingPathComponent("packages.golden_gate.jws.json"))
        do {
            _ = try read(intel)
            preconditionFailure("A mismatched platform was accepted")
        } catch HomebrewCatalog.CatalogError.wrongPlatform {}

        try Sample(payload: "{}", signature: packages.signature).write(to: source)
        do {
            _ = try read(arm)
            preconditionFailure("An unsigned replacement was accepted")
        } catch HomebrewCatalog.CatalogError.invalidSignature {}
        print("PASS: Homebrew catalogs, signatures, exact OS/CPU variants, same-name formulae and casks, typed arguments")
    }

    private static func checkPackageIdentity() {
        let formula = HomebrewSearchResult.summary(name: "homebrew/core/example", isCask: false,
                                                   displayName: nil, description: nil, version: "1_3")
        let cask = HomebrewSearchResult.summary(name: "homebrew/cask/example", isCask: true,
                                                displayName: nil, description: nil, version: "7,101")
        let installed = InstalledPackage(name: "example", displayName: nil, description: nil, version: "1_2",
                                         isCask: false, isPinned: true, tap: nil, tapRbPath: nil, installedOnRequest: true)
        precondition(formula.packageID == installed.packageID)
        precondition(cask.packageID == HomebrewPackageID(name: "example", isCask: true))
        precondition(!Set([formula.packageID]).contains(cask.packageID))
        let formulaID = HomebrewPackageID.formulaBundleIdentifier("example")
        precondition(formulaID == "com.homebrew.formula.example")
        precondition(!HomebrewPackageID.isCaskForUpdate(name: "example", bundleIdentifier: formulaID))
        precondition(HomebrewPackageID.isCaskForUpdate(name: "example", bundleIdentifier: "org.example.app"))
        precondition(HomebrewPackageID.isCaskForUpdate(name: "example", bundleIdentifier: formulaID + ".other"))
        precondition(formula.packageID.installDirectory == "Cellar" && cask.packageID.installDirectory == "Caskroom")

        let formulaUpdate = HomebrewOutdatedPackage(name: "example", installedVersion: "1_2",
                                                    availableVersion: "1_3", isPinned: true, isCask: false)
        let appUpdate = HomebrewOutdatedPackage(name: "example", installedVersion: "6,99",
                                                availableVersion: "7,101", isPinned: false, isCask: true)
        let versions = HomebrewOutdatedPackage.index([appUpdate, formulaUpdate, appUpdate])
        precondition(versions.count == 2)
        precondition(versions[formula.packageID] == OutdatedVersionInfo(installed: "1_2", available: "1_3"))
        precondition(versions[cask.packageID] == OutdatedVersionInfo(installed: "6", available: "7"))
        precondition(HomebrewOutdatedPackage.index([formulaUpdate])[cask.packageID] == nil)

        // Inspect argument vectors only. A qualified tap name must survive the short-name lookup.
        for (package, flag) in [(formula, "--formula"), (cask, "--cask")] {
            let upgrade = HomebrewPackageID.arguments(.upgrade, name: package.name, cask: package.isCask)
            precondition(upgrade == ["upgrade", flag, package.name])
            let uninstall = HomebrewPackageID.arguments(.uninstall, name: package.name, cask: package.isCask,
                                                        options: ["--ignore-dependencies"])
            precondition(uninstall == ["uninstall", flag, "--ignore-dependencies", package.name])
            let info = HomebrewPackageID.arguments(.info, name: package.name, cask: package.isCask, options: ["--json=v2"])
            precondition(info == ["info", flag, "--json=v2", package.name])
        }
        precondition(HomebrewPackageID.arguments(.upgrade, name: "--force", cask: false) == nil)
        precondition(HomebrewPackageID.arguments(.uninstall, name: "../example", cask: true) == nil)
    }

    // Synthetic PS512 fixtures signed once with a disposable test key.
    // Only the public half is retained. Tests need no Keychain or Homebrew access.
    private static let publicKey = """
    -----BEGIN RSA PUBLIC KEY-----
    MIIBCgKCAQEA6GkEk4tTqC7/7E4q/KlgAKMnmEMt+MC1bkyDOA/f9h65QmFQN3sH
    3NqECbmSibgwpk84I23ZxhMmxtqbkSBST9J7JfNK/yw8oInejHDamOxqHB07UdFG
    Ls59Fc9loFQKeN3/HFxXK+tBI2NqO2M751zgFJE6BLQ13Nmlml3ehQ8WRlz0xvwi
    CqS0g4lPxkLsIfY4812DxlJuviACFUzFxuwRHpSxuK9V6RRhKjsTclkWO+hkSS3e
    XSZXq6GQsawtualqPBp3+Lm7kve1nSMLw7J7ZGP9GYGlaWKlNcCENErW07d5Kb1p
    dXZqnnG29NpH79YfWPWnUhGGQbKS5mB8dwIDAQAB
    -----END RSA PUBLIC KEY-----
    """

    private static let cask = Sample(
        payload: #"[{"token":"example","name":["Example"],"version":"1.0","bundle_version":"100","variations":{"arm64_golden_gate":{"version":"2.0","bundle_version":"200","bundle_short_version":"2"},"golden_gate":{"version":"3.0","bundle_version":"300"},"arm64_tahoe":{"version":"4.0","bundle_version":"400"}}},{"token":"--force"}]"#,
        signature: "BR29I1UCIcRi1RrKzMU4DRy5UmLLjm8CbODIs6ApLDElDhxIo92YnwqolkxDHCMSJiF4heR2AhnYNaBAaZ7RWFmQUkC0rrj_HRYbLrTSA__W3ULYijGM7xLlCBm3kKohfDLsYHe5NdVDD0nZBBPKhz2RDpHzquDPU8XdkZ4xnJJucXkVKJis36RCf-tc7xD1BF1c3XDhnMj6HNBUvZ7jFxweQHsx-2dIff1g9hWv4dPdFdzmwHKEgfZeJKHbalPzjGKqfqg-KhWYUNXbN0ywRV-Tn6uOrlEZ49tfhgpVpSZ0qD8xPCtonR5QOKslMyxOqCJDkgAUWUsJWmlEp5_klA"
    )
    private static let formula = Sample(
        payload: #"[{"name":"libtest","versions":{"stable":"4.0"},"revision":2,"variations":{"arm64_golden_gate":{"versions":{"stable":"4.1"},"revision":3}}}]"#,
        signature: "5UeYWllDjjpDG3BecH4WqnyWqc7Ee9uwBaoWhoX1XYZ7AWX9HEkGjQDZaS2kW_S9DNAegOcyh9mLUpSVFMH7vMIvVf6jbO53M08PxLuz9KmgWaOcaSdH2xkC0o8XsuFGSF_0bHhT8i3WbqgQBIyNo61JFtcpxcO2EoPggSNnpw86d5Mkz1KIkC8vEKxaMjaHT-zFZalZSnfW80kJrx4DKR2w7qAZrh92tkw1zMtZXIZ6RPN4rjyZ_EGee5RFfBtIzXmROkuXkLXu5yQyP0kMzrvZ1bCR5SZeewP5HHnu8uwY5oGFs9F5G1GWBk1xVGsEcyD-PhNrumtGYwIiukvUcA"
    )
    private static let packages = Sample(
        payload: #"{"metadata":{"bottle_tag":"arm64_golden_gate"},"formulae":{"lib@3":{"stable_version":"3.4","revision":1,"desc":"Library"}},"casks":{"reader":{"version":"2,68","names":["Reader","Alias"],"desc":"Read documents"},"owner/tap/other":{"version":"1"}}}"#,
        signature: "0dDC0gcHf7RrusdlyQiNr9z8CH72Auno4iS6rQBQU9oJAg920ID11JqkPUSQh7Re7PYTweRP6gyRagA45oyHrxfNHmKua15fxxnAPWjSlJ7TtsMnCDIP8zmwmOY0IuggFIWAvQ4X_fyPQnADO4WFWjZEr1nuioxKPsQxR9SUdtzdd99cVS9yMnD0GUrJ-pBpaTw36V1dsddJGADWeC2QSyK55MikyffYMQav1ANJQSUsLqlxGbU0bOhJNaFHzs2F9SJwqdxunEr0fMrxWD3rPsEeNON6W8A9LurC5nCR1Tptf68WT3pOQ0-IxxLGsIfoMK1FsrlaL6VBrSEJoyZp1g"
    )

    private struct Sample {
        let payload: String
        let signature: String

        func write(to source: URL, sidecar: URL? = nil) throws {
            let header = "eyJhbGciOiJQUzUxMiIsImI2NCI6ZmFsc2UsImNyaXQiOlsiYjY0Il19"
            var fields: [String: Any] = ["protected": header, "signature": signature]
            fields["header"] = ["kid": "homebrew-1"]
            let envelope: [String: Any] = ["payload": payload, "signatures": [fields]]
            try JSONSerialization.data(withJSONObject: envelope).write(to: source)
            if let sidecar {
                var info = stat()
                precondition(lstat(source.path, &info) == 0)
                fields["header"] = nil
                fields["source_size"] = info.st_size
                fields["source_mtime_ns"] = info.st_mtimespec.tv_sec * 1_000_000_000 + info.st_mtimespec.tv_nsec
                try (JSONSerialization.data(withJSONObject: fields) + Data([10]) + Data(payload.utf8)).write(to: sidecar)
            }
        }
    }
}

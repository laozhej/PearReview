// Personal Pear Review additions. Distributed under LICENSE.md.
import SwiftUI
import XCTest

final class LicenseDocumentTests: XCTestCase {
    func testCompleteNoticesInResources() throws {
        let bundle = Bundle(for: Self.self)
        let all = LicenseDocument.allCases
        XCTAssertEqual(Set(all.map(\.file)).count, all.count)
        for entry in all {
            let text = try entry.read(in: bundle)
            XCTAssertGreaterThan(text.count, 900, entry.file)
            if entry == .pearcleaner || entry == .changes {
                XCTAssertTrue(text.contains("Commons Clause"))
                XCTAssertTrue(text.contains("Licensor: alienator88"))
            }
        }
        let notice = try LicenseDocument.changes.read(in: bundle)
        XCTAssertTrue(notice.contains(LicenseDocument.upstream.lastPathComponent))
        XCTAssertTrue(try LicenseDocument.parser.read(in: bundle).contains("Runtime Library Exception"))
        XCTAssertTrue(try LicenseDocument.sparkle.read(in: bundle).contains("EXTERNAL LICENSES"))
    }

    @MainActor
    func testLicenseSheetFitsCompactSize() throws {
        _ = NSApplication.shared
        let host = NSHostingController(rootView: LicenseSheet(bundle: Bundle(for: Self.self)))
        // NSHostingView.fittingSize returns the ideal 600 × 460 size. Check
        // how the sheet responds to a smaller window's actual proposal.
        for proposal in [NSSize(width: 520, height: 320), NSSize(width: 600, height: 460)] {
            let size = host.sizeThatFits(in: proposal)
            XCTAssertEqual(size.width, proposal.width, accuracy: 1)
            XCTAssertEqual(size.height, proposal.height, accuracy: 1)
        }
    }

    func testLicenseSearchAndPackagedTranslations() throws {
        let bundle = Bundle(for: Self.self)
        let index = SettingsItem.SearchIndex(bundle: bundle)
        for query in ["Apache", "Commons Clause", "许可证", "授權條款", "Sparkle"] {
            XCTAssertEqual(index.matches(query, deepSearch: false), [.licenses])
        }
        for locale in ["zh-Hans", "zh-Hant", "zh-HK"] {
            let url = try XCTUnwrap(bundle.url(forResource: locale, withExtension: "lproj"))
            let resources = try XCTUnwrap(Bundle(url: url))
            for key in ["Sorting results", "Licenses and notices", "Unable to read the license file.",
                        "Upstream Repository", "Upstream Releases", "Upstream Issues",
                        "Export Scan Report…", "Export failed", "Cannot verify app ownership.",
                        "macOS could not verify running or registered apps. Retry in a logged-in desktop session.",
                        "The report includes full paths for all results, even those hidden by a filter."] {
                XCTAssertNotEqual(resources.localizedString(forKey: key, value: nil, table: nil), key)
            }
        }
    }
}

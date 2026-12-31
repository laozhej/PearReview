// Modified for Pear Review. Replaces the private PackageKit interface from Pearcleaner.
// Distributed under LICENSE.md.
import Foundation

enum PKGManager {
    typealias Receipt = ReceiptCatalog.Record

    static func getAllPackages(volume: String = "/") -> [Receipt] {
        guard volume == "/" else { return [] }
        return ReceiptCatalog().records
    }

    static func getPackageInfo(from receipt: Receipt) -> PackageInfo? {
        guard receipt.stillCurrent() else { return nil }
        let plist = receipt.metadata
        let date = (plist["InstallDate"] as? Date).map { String(Int($0.timeIntervalSince1970)) } ?? ""
        return PackageInfo(
            packageId: receipt.identifier, packageName: receipt.identifier,
            packageFileName: plist["PackageFileName"] as? String ?? "",
            version: receipt.version, installDate: date,
            installProcessName: plist["InstallProcessName"] as? String ?? "",
            bomFiles: [], receiptPath: receipt.files[0].path, installLocation: receipt.location,
            packageGroups: plist["PackageGroups"] as? [String] ?? [],
            additionalInfo: plist["AdditionalInformation"] as? String ?? "",
            readOnly: receipt.readOnly, receiptStamps: receipt.stamps,
            receiptStoragePaths: receipt.files.map(\.path), totalSizeFromBOM: 0, totalFilesInBOM: 0)
    }

    /// Do not spawn a process per package just to draw the first list.
    static func getBOMInfo(for receipt: Receipt) -> (totalSize: Int64, fileCount: Int)? {
        guard receipt.stillCurrent(), let bom = receipt.files.first(where: { $0.pathExtension == "bom" }),
              let data = ReceiptCatalog.read("/usr/bin/lsbom", ["-f", "-p", "s", bom.path], limit: 8 << 20),
              let text = String(data: data, encoding: .utf8), receipt.stillCurrent() else { return nil }
        var total: Int64 = 0, count = 0
        for line in text.split(separator: "\n") {
            guard let bytes = Int64(line), bytes >= 0, total <= Int64.max - bytes else { return nil }
            total += bytes
            count += 1
        }
        return (total, count)
    }

    static func getPackageFiles(receipt: Receipt, installLocation: String) -> [String] {
        readPackageFiles(receipt: receipt, installLocation: installLocation) ?? []
    }

    static func readPackageFiles(receipt: Receipt, installLocation: String) -> [String]? {
        guard receipt.location == installLocation, receipt.stillCurrent() else { return nil }
        guard receipt.files.contains(where: { $0.pathExtension == "bom" }) else { return [] }
        // Large, valid receipts can take more than 12 seconds to export.
        guard let data = ReceiptCatalog.read("/usr/sbin/pkgutil", ["--export-plist", receipt.identifier],
                                             limit: 16 << 20, timeout: 45),
              receipt.stillCurrent() else { return nil }
        return ReceiptCatalog.manifest(data, for: receipt)
    }

    /// Validate metadata and storage identities again just before using the review.
    static func current(_ package: PackageInfo) -> Receipt? {
        guard let record = getAllPackages().first(where: { $0.identifier == package.packageId }),
              record.stamps == package.receiptStamps, record.readOnly == package.readOnly,
              record.files.map(\.path) == package.receiptStoragePaths,
              let now = getPackageInfo(from: record), now.version == package.version,
              now.installDate == package.installDate, now.installLocation == package.installLocation else { return nil }
        return record
    }
}

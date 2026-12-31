// Personal Pear Review additions. These temporary fixtures are never executed.
import Foundation
import MachO

enum AppArchitectureTests {
    private typealias Slice = (type: cpu_type_t, subtype: cpu_subtype_t)

    private static func bytes<T>(_ value: T) -> Data {
        withUnsafeBytes(of: value) { Data($0) }
    }

    private static func thin(_ slice: Slice) -> Data {
        bytes(mach_header_64(magic: MH_MAGIC_64, cputype: slice.type, cpusubtype: slice.subtype,
                             filetype: UInt32(MH_EXECUTE), ncmds: 0, sizeofcmds: 0, flags: 0, reserved: 0))
    }

    private static func fat(_ slices: [Slice]) -> Data {
        var data = bytes(fat_header(magic: FAT_MAGIC.bigEndian, nfat_arch: UInt32(slices.count).bigEndian))
        let stride = 16_384
        for (index, slice) in slices.enumerated() {
            data += bytes(fat_arch(cputype: slice.type.bigEndian, cpusubtype: slice.subtype.bigEndian,
                                   offset: UInt32((index + 1) * stride).bigEndian,
                                   size: UInt32(thin(slice).count).bigEndian, align: UInt32(14).bigEndian))
        }
        for (index, slice) in slices.enumerated() {
            data.count = (index + 1) * stride
            data += thin(slice)
        }
        return data
    }

    static func run(in root: URL) throws {
        precondition(!Arch.empty.supportsThinningTarget && Arch.universal.supportsThinningTarget)
        #if arch(arm64)
        precondition(!Arch.intel.supportsThinningTarget && Arch.arm.supportsThinningTarget)
        #elseif arch(x86_64)
        precondition(!Arch.arm.supportsThinningTarget && Arch.intel.supportsThinningTarget)
        #endif
        for family in Arch.allCases {
            precondition(family.matches(nil, pending: true) && family.matches(nil, pending: false))
            for filter in Arch.allCases {
                precondition(!family.matches(filter, pending: true))
                precondition(family.matches(filter, pending: false) == (family == filter))
            }
        }
        // Work on a physical path. The thinning reader rejects symlinks
        // in any component, including the /var alias in NSTemporaryDirectory().
        let directory = URL(fileURLWithPath: ScanPath.key(root.path), isDirectory: true)
            .appendingPathComponent("Arch Fixtures")
        let app = directory.appendingPathComponent("Example.app")
        let inner = directory.appendingPathComponent("Mobile.app/Wrapper/Inner.app")
        let macOS = app.appendingPathComponent("Contents/MacOS")
        let executable = macOS.appendingPathComponent("Example")
        let manager = FileManager.default
        try manager.createDirectory(at: macOS, withIntermediateDirectories: true)
        try manager.createDirectory(at: inner, withIntermediateDirectories: true)
        func plist(_ name: String) throws -> Data {
            try PropertyListSerialization.data(fromPropertyList: ["CFBundleExecutable": name],
                                               format: .binary, options: 0)
        }
        let info = app.appendingPathComponent("Contents/Info.plist")
        try plist("Example").write(to: info)
        try plist("Mobile").write(to: inner.appendingPathComponent("Info.plist"))
        let arm: Slice = (CPU_TYPE_ARM64, CPU_SUBTYPE_ARM64_ALL)
        let armE: Slice = (CPU_TYPE_ARM64, CPU_SUBTYPE_ARM64E)
        let intel: Slice = (CPU_TYPE_X86_64, CPU_SUBTYPE_X86_64_ALL)
        let mobile = inner.appendingPathComponent("Mobile")
        try thin(arm).write(to: mobile)
        precondition(checkAppBundleArchitecture(at: inner.path) == .arm)
        precondition(checkAppBundleArchitecture(at: app.path) == .empty)
        func check(_ contents: Data, _ expected: Arch, line: UInt = #line) throws {
            try contents.write(to: executable, options: .atomic)
            precondition(checkAppBundleArchitecture(at: app.path) == expected, "Incorrect architecture", line: line)
        }
        try check(thin(intel), .intel)
        try check(thin(arm), .arm)
        try check(fat([intel, arm]), .universal)
        let preview = thinAppBundle(at: app, dryRun: true)
        let unchanged = try Data(contentsOf: executable)
        precondition(preview.0 && unchanged == fat([intel, arm]))
        let pair = try getArchitectureSliceSizes(from: executable.path)
        precondition(pair?.intel == UInt32(thin(intel).count) && pair?.arm == UInt32(thin(arm).count))
        precondition((preview.1?["pre"] ?? 0) > (preview.1?["post"] ?? 0))
        let link = directory.appendingPathComponent("Alias")
        try manager.createSymbolicLink(at: link, withDestinationURL: executable)
        precondition(!thinBinaryUsingMachO(executablePath: link.path))
        let hard = directory.appendingPathComponent("Hard link")
        try manager.linkItem(at: executable, to: hard)
        precondition(!thinBinaryUsingMachO(executablePath: hard.path))
        try manager.removeItem(at: hard)
        let result = thinAppBundle(at: app)
        let bytesAfter = try Data(contentsOf: executable)
        #if arch(arm64)
        precondition(result.0 && bytesAfter == thin(arm))
        #else
        precondition(result.0 && bytesAfter == thin(intel))
        #endif
        precondition(!thinAppBundle(at: app).0)
        try check(fat([arm, armE]), .arm)
        let sameFamily = thinAppBundle(at: app, dryRun: true)
        precondition(sameFamily.0 && sameFamily.1?["pre"] == sameFamily.1?["post"])
        precondition(!thinAppBundle(at: app).0)
        let retained = try Data(contentsOf: executable)
        precondition(retained == fat([arm, armE]))
        let noCandidates = directory.appendingPathComponent("Empty.app")
        try manager.createDirectory(at: noCandidates, withIntermediateDirectories: false)
        precondition(!recursivelyThinBundle(at: noCandidates).success)
        try check(fat([(CPU_TYPE_POWERPC64, 0)]), .empty)
        try check(fat([intel, arm]).prefix(48), .empty)
        let truncated = try getArchitectureSliceSizes(from: executable.path)
        precondition(truncated == nil)
        try check(bytes(fat_header(magic: FAT_MAGIC.bigEndian, nfat_arch: UInt32.max)), .empty)
        try check(thin(intel).prefix(8), .empty)
        try check(Data("#!/bin/sh\n".utf8), .empty)
        try manager.createSymbolicLink(at: macOS.appendingPathComponent("Alias"), withDestinationURL: mobile)
        try plist("Alias").write(to: info)
        precondition(checkAppBundleArchitecture(at: app.path) == .empty)
        try thin(intel).write(to: app.appendingPathComponent("Contents/Outside"))
        try plist("../Outside").write(to: info)
        precondition(checkAppBundleArchitecture(at: app.path) == .empty)
        print("PASS: native, Intel, universal and wrapped apps, preview, synthetic thinning, skipped binaries and replacement")
    }
}

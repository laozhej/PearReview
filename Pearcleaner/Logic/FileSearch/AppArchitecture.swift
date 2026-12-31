// Personal Pear Review additions. Distributed under LICENSE.md.
// Arch extracted from AppState.swift by Alin Lupascu, modified 2026-12-29.
import Foundation
import MachO.dyld.utils

enum Arch: CaseIterable {
    case arm
    case intel
    case universal
    case empty

    var filterTitle: String {
        switch self {
        case .arm: return String(localized: "Apple silicon only")
        case .intel: return String(localized: "Intel only")
        case .universal: return String(localized: "Universal")
        case .empty: return String(localized: "Unknown architecture")
        }
    }

    // A pending row has a placeholder .empty value. It belongs only in All Apps.
    func matches(_ selected: Arch?, pending: Bool) -> Bool {
        guard let selected else { return true }
        return !pending && self == selected
    }

    // The thinning code keeps the build's CPU family in embedded frameworks.
    // An Intel-only app still needs its Intel dependencies on Apple silicon.
    var supportsThinningTarget: Bool {
        #if arch(arm64)
        return self == .arm || self == .universal
        #elseif arch(x86_64)
        return self == .intel || self == .universal
        #else
        return false
        #endif
    }

    var type: String {
        switch self {
        case .arm:
            return "arm"
        case .intel:
            return "intel"
        case .universal:
            return String(localized: "universal")
        case .empty:
            return ""
        }
    }
}

/// Read the main executable afresh, including when an app was replaced in place.
/// For wrapped iOS apps the caller supplies the inner, flat bundle.
func checkAppBundleArchitecture(at appBundlePath: String) -> Arch {
    guard appBundlePath.hasPrefix("/"), !appBundlePath.contains("\0") else { return .empty }
    let app = URL(fileURLWithPath: appBundlePath, isDirectory: true)
    let executable: URL
    do {
        let mac = try ScanPath.propertyList(app.appendingPathComponent("Contents/Info.plist", isDirectory: false))
        let info = try mac ?? ScanPath.propertyList(app.appendingPathComponent("Info.plist", isDirectory: false))
        guard let name = info?["CFBundleExecutable"] as? String, !name.isEmpty, name != ".", name != "..",
              !name.contains("/"), !name.contains("\0") else { return .empty }
        let directory = mac == nil ? app : app.appendingPathComponent("Contents/MacOS", isDirectory: true)
        executable = directory.appendingPathComponent(name, isDirectory: false)
    } catch {
        return .empty
    }

    let fd = open(ScanPath.key(executable.path), O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC)
    guard fd >= 0 else { return .empty }
    defer { close(fd) }
    var file = stat()
    guard fstat(fd, &file) == 0, file.st_mode & S_IFMT == S_IFREG else { return .empty }

    // dyld validates the slice table without allocating from a declared
    // slice count. arm64 and arm64e are one family, as are x86_64 and x86_64h.
    var families = Set<cpu_type_t>()
    let status = macho_for_each_slice_in_fd(fd) { header, _, size, _ in
        guard size >= MemoryLayout<mach_header_64>.size, header.pointee.magic == MH_MAGIC_64,
              header.pointee.filetype == MH_EXECUTE else { return }
        families.insert(header.pointee.cputype)
    }
    guard status == 0 else { return .empty }
    switch (families.contains(CPU_TYPE_ARM64), families.contains(CPU_TYPE_X86_64)) {
    case (true, true): return .universal
    case (true, false): return .arm
    case (false, true): return .intel
    case (false, false): return .empty
    }
}

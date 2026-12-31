// Modified for the personal Pear Review build on 2026-12-29.
//
//  Lipo.swift
//  Pearcleaner
//
//  Created by Alin Lupascu on 4/10/25.
//

import Foundation
import MachO.dyld.utils


// Preview and execution accept only a validated pair of 64-bit slices.
// Keep unknown formats, single-family variants and extra slices intact.
private struct ThinningPair {
    struct Slice {
        let offset: UInt64
        let size: UInt32
    }
    let arm: Slice
    let intel: Slice
    let full: UInt32

    init?(_ handle: FileHandle) {
        var info = stat()
        guard fstat(handle.fileDescriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_nlink == 1, let length = UInt32(exactly: info.st_size),
              let header = try? handle.read(upToCount: 8), header.count == 8,
              header.withUnsafeBytes({ $0.loadUnaligned(as: UInt32.self).bigEndian }) == FAT_MAGIC,
              header.withUnsafeBytes({ $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self).bigEndian }) == 2
        else { return nil }

        var slices: [cpu_type_t: Slice] = [:]
        let status = macho_for_each_slice_in_fd(handle.fileDescriptor) { header, offset, size, _ in
            guard size >= MemoryLayout<mach_header_64>.size, offset <= length, size <= UInt64(length) - offset,
                  header.pointee.magic == MH_MAGIC_64,
                  [UInt32(MH_EXECUTE), UInt32(MH_DYLIB), UInt32(MH_BUNDLE)].contains(header.pointee.filetype) else { return }
            slices[header.pointee.cputype] = Slice(offset: offset, size: UInt32(size))
        }
        guard status == 0, let arm = slices[CPU_TYPE_ARM64], let intel = slices[CPU_TYPE_X86_64],
              arm.offset + UInt64(arm.size) <= intel.offset || intel.offset + UInt64(intel.size) <= arm.offset
        else { return nil }
        self.arm = arm
        self.intel = intel
        full = length
    }
}

private func openBinary(_ path: String, writable: Bool = false) -> FileHandle? {
    guard path.hasPrefix("/"), !path.contains("\0") else { return nil }
    let fd = open(path, (writable ? O_RDWR : O_RDONLY) | O_NOFOLLOW_ANY | O_CLOEXEC | O_NONBLOCK)
    guard fd >= 0 else { return nil }
    var info = stat()
    guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
        close(fd)
        return nil
    }
    return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
}

// Function to thin an entire app bundle with size tracking
public func thinAppBundle(at bundlePath: URL, dryRun: Bool = false) -> (Bool, [String: UInt64]?) {
    // Get the total bundle size before thinning
    let preTotalSize = UInt64(totalSizeOnDisk(for: bundlePath))
    
    let result = recursivelyThinBundle(at: bundlePath, dryRun: dryRun)
    
    if result.success {
        if dryRun {
            // For dry run, calculate estimated post-size based on binary savings
            let binarySavings = result.sizes?["binarySavings"] ?? 0
            let estimatedPostSize = preTotalSize > binarySavings ? preTotalSize - binarySavings : preTotalSize
            let sizes = ["pre": preTotalSize, "post": estimatedPostSize]
            return (true, sizes)
        } else {
            // For real thinning, get the actual bundle size after thinning
            let postTotalSize = UInt64(totalSizeOnDisk(for: bundlePath))
            let sizes = ["pre": preTotalSize, "post": postTotalSize]
            return (true, sizes)
        }
    } else {
        return (result.success, result.sizes)
    }
}

// Recursively thin all binaries in a bundle
func recursivelyThinBundle(at path: URL, dryRun: Bool = false) -> (success: Bool, sizes: [String: UInt64]?) {
    let fileManager = FileManager.default

    guard let enumerator = fileManager.enumerator(at: path,
                                                  includingPropertiesForKeys: [.isDirectoryKey, .isExecutableKey],
                                                  options: [.skipsHiddenFiles]) else {
        print("Bundle Error: Could not enumerate bundle contents")
        return (false, nil)
    }

    var changed = false
    var totalPreSize: UInt64 = 0
    var totalPostSize: UInt64 = 0

    // Collect all file URLs first to avoid keeping enumerator handles open
    var candidateFiles: [URL] = []
    autoreleasepool {
        for case let fileURL as URL in enumerator {
            autoreleasepool {
                // Skip directories early
                let resourceValues = try? fileURL.resourceValues(forKeys: [.isDirectoryKey])
                if resourceValues?.isDirectory == true {
                    return
                }
                candidateFiles.append(fileURL)
            }
        }
    }

    // Process files in batches to limit memory and file descriptor usage
    let batchSize = 50
    for batchStart in stride(from: 0, to: candidateFiles.count, by: batchSize) {
        autoreleasepool {
            let batchEnd = min(batchStart + batchSize, candidateFiles.count)
            let batch = Array(candidateFiles[batchStart..<batchEnd])

            for fileURL in batch {
                autoreleasepool {
                    guard shouldThinFile(fileURL) else { return }
                    if dryRun {
                        guard let sizes = try? getArchitectureSliceSizes(from: fileURL.path) else { return }
                        totalPreSize += UInt64(sizes.full)
                        #if arch(arm64)
                        totalPostSize += UInt64(sizes.arm)
                        #else
                        totalPostSize += UInt64(sizes.intel)
                        #endif
                    } else if let before = try? fileManager.attributesOfItem(atPath: fileURL.path)[.size] as? UInt64,
                              thinBinaryUsingMachO(executablePath: fileURL.path) {
                        changed = true
                        if let after = try? fileManager.attributesOfItem(atPath: fileURL.path)[.size] as? UInt64 {
                            totalPreSize += before
                            totalPostSize += after
                        }
                    }
                }
            }
        }
    }

    // A preview may legitimately find zero savings. An actual no-op must
    // not be reported as success or trigger follow-up translation pruning.
    let success = dryRun || changed
    var sizes: [String: UInt64]? = nil

    if totalPreSize > 0 {
        if dryRun {
            // For dry run, include the binary savings calculation
            let binarySavings = totalPreSize > totalPostSize ? totalPreSize - totalPostSize : 0
            sizes = ["pre": totalPreSize, "post": totalPostSize, "binarySavings": binarySavings]
        } else {
            // For real thinning, just include pre/post
            sizes = ["pre": totalPreSize, "post": totalPostSize]
        }
    }

    return (success, sizes)
}

// Determine if a file should be thinned
func shouldThinFile(_ url: URL) -> Bool {
    // Check if it's an executable binary
    return isExecutableBinary(url)
}

// Find the app bundle path by traversing up the directory tree
func findAppBundlePath(from url: URL) -> URL {
    var currentURL = url
    
    // Keep going up until we find a .app bundle or reach the root
    while currentURL.path != "/" {
        if currentURL.pathExtension == "app" {
            return currentURL
        }
        currentURL = currentURL.deletingLastPathComponent()
    }
    
    // Fallback: assume it's a traditional app bundle structure
    var fallbackURL = url
    while fallbackURL.path != "/" && !fallbackURL.path.hasSuffix(".app") {
        fallbackURL = fallbackURL.deletingLastPathComponent()
    }
    
    return fallbackURL
}

// Check if a file is an executable binary
public func isExecutableBinary(_ url: URL) -> Bool {
    // First check file extension for known binary types
    let pathExtension = url.pathExtension.lowercased()
    let knownBinaryExtensions = ["dylib", "so", "bundle"]

    // If it's a known binary extension, assume it's a binary (faster than reading file)
    if knownBinaryExtensions.contains(pathExtension) {
        return true
    }

    // Special handling for bundle structures that might contain binaries
    // (.appex, .xpc, .framework are bundles, but we want to check their executables inside)
    let bundleExtensions = ["appex", "xpc", "framework"]
    if bundleExtensions.contains(pathExtension) {
        // These are bundles - the enumerator will traverse into them
        // and find the actual executable inside
        return false
    }

    // For other files, check magic numbers - use FileHandle to read only 4 bytes
    guard let fileHandle = openBinary(url.path) else {
        return false
    }

    defer {
        try? fileHandle.close()
    }

    guard let magicData = try? fileHandle.read(upToCount: 4), magicData.count == 4 else {
        return false
    }

    let magic = magicData.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
    let FAT_MAGIC: UInt32 = 0xcafebabe
    let FAT_MAGIC_SWAPPED: UInt32 = 0xbebafeca // Little-endian version
    let MH_MAGIC_64: UInt32 = 0xfeedfacf
    let MH_CIGAM_64: UInt32 = 0xcffaedfe
    let MH_MAGIC: UInt32 = 0xfeedface
    let MH_CIGAM: UInt32 = 0xcefaedfe

    return magic == FAT_MAGIC || magic == FAT_MAGIC_SWAPPED ||
           magic == MH_MAGIC_64 || magic == MH_CIGAM_64 ||
           magic == MH_MAGIC || magic == MH_CIGAM
}

// Helper function to thin a binary using Mach-O APIs
public func thinBinaryUsingMachO(executablePath: String) -> Bool {
    let executableURL = URL(fileURLWithPath: executablePath)
    let appBundlePath = findAppBundlePath(from: executableURL)

    return autoreleasepool {
        do {
            guard let fileHandle = openBinary(executablePath, writable: true) else { return false }
            defer { try? fileHandle.close() }
            guard let pair = ThinningPair(fileHandle) else { return false }
            #if arch(arm64)
            let target = pair.arm
            #else
            let target = pair.intel
            #endif
            try fileHandle.seek(toOffset: target.offset)
            guard let extractedData = try fileHandle.read(upToCount: Int(target.size)),
                  extractedData.count == Int(target.size) else { return false }
            // Keep the validated descriptor. Reopening by path here could write
            // to a different item after a rename or symlink replacement.
            guard try fileHandle.seekToEnd() == UInt64(pair.full) else { return false }
            try fileHandle.seek(toOffset: 0)
            try fileHandle.write(contentsOf: extractedData)
            try fileHandle.truncate(atOffset: UInt64(target.size))

            // Update file timestamp to refresh Finder bundle size right away
            if !appBundlePath.path.isEmpty && appBundlePath.path != "/" {
                try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: appBundlePath.path)
            }

            return true

        } catch {
            print("Mach-O Error: \(error)")
            return false
        }
    }
}

// Get the size of different architecture slices in a Mach-O binary
public func getArchitectureSliceSizes(from executablePath: String) throws -> (arm: UInt32, intel: UInt32, full: UInt32)? {
    guard let fileHandle = openBinary(executablePath) else { throw CocoaError(.fileReadUnknown) }
    defer { try? fileHandle.close() }
    guard let pair = ThinningPair(fileHandle) else { return nil }
    return (arm: pair.arm.size, intel: pair.intel.size, full: pair.full)
}

// Get size of files (logical size - matches Finder)
public func totalSizeOnDisk(for paths: [URL]) -> Int64 {
    totalSizeOnDisk(for: paths, cancellation: nil)
}

func totalSizeOnDisk(for paths: [URL], cancellation: Progress?) -> Int64 {
    let fileManager = FileManager.default
    var totalFileSize: Int64 = 0

    for url in paths {
        if cancellation?.isCancelled == true { return 0 }
        var isDirectory: ObjCBool = false
        if fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) {
            let keys: [URLResourceKey] = [.fileSizeKey]
            if isDirectory.boolValue {

                //MARK: Directory Size
                if let enumerator = fileManager.enumerator(at: url, includingPropertiesForKeys: keys, errorHandler: nil) {
                    for case let fileURL as URL in enumerator {
                        if cancellation?.isCancelled == true { return 0 }
                        do {
                            if let size = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize {
                                totalFileSize += Int64(size)
                            }
                        }
                    }
                }
            } else {
                //MARK: File Size
                do {
                    if let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize {
                        totalFileSize += Int64(size)
                    }
                }
            }
        }
    }

    return totalFileSize
}



public func totalSizeOnDisk(for path: URL) -> Int64 {
    return totalSizeOnDisk(for: [path])
}

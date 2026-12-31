// Personal Pear Review additions. Distributed under LICENSE.md.
import Darwin
import Foundation

/// Read names and types from directory entries. Request attributes only on
/// volumes that omit d_type, and never follow a link to classify an entry.
enum ScanDirectory {
    struct Entry {
        let name: String
        let isDirectory: Bool
    }

    /// Identity and generation belong to the opened directory. They validate
    /// immediate entry names and types only, never child contents or sizes.
    fileprivate struct Stamp: Equatable {
        let device: dev_t
        let inode: ino_t
        let generation: UInt32
        let changeSeconds: time_t
        let changeNanos: Int

        init?(_ fd: Int32) {
            var info = stat()
            guard fstat(fd, &info) == 0 else { return nil }
            var request = attrlist()
            request.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
            request.commonattr = UInt32(ATTR_CMN_GEN_COUNT)
            var result: (length: UInt32, generation: UInt32) = (0, 0)
            let length = MemoryLayout.size(ofValue: result)
            guard fgetattrlist(fd, &request, &result, length, UInt32(FSOPT_ATTR_CMN_EXTENDED)) == 0,
                  result.length == length, result.generation != 0 else { return nil }
            device = info.st_dev
            inode = info.st_ino
            generation = result.generation
            changeSeconds = info.st_ctimespec.tv_sec
            changeNanos = info.st_ctimespec.tv_nsec
        }
    }

    /// Shared immutable listings, with hit accounting scoped to one GUI scan.
    /// No deletion candidates, ownership decisions or errors are cached.
    final class Cache: @unchecked Sendable {
        private final class Snapshot {
            let stamp: Stamp
            let entries: [Entry]

            init(_ stamp: Stamp, _ entries: [Entry]) {
                self.stamp = stamp
                self.entries = entries
            }
        }

        private static let listings: NSCache<NSString, Snapshot> = {
            let store = NSCache<NSString, Snapshot>()
            store.countLimit = 8192
            store.totalCostLimit = 16 * 1024 * 1024
            return store
        }()

        private let lock = NSLock()
        private var hits = 0
        var hitCount: Int { lock.withLock { hits } }

        fileprivate func lookup(_ path: String, stamp: Stamp) -> [Entry]? {
            guard let snapshot = Self.listings.object(forKey: path as NSString),
                  snapshot.stamp == stamp else { return nil }
            lock.withLock { hits += 1 }
            return snapshot.entries
        }

        fileprivate func store(_ entries: [Entry], path: String, stamp: Stamp) {
            let cost = entries.reduce(128 + path.utf8.count) {
                $0 + 96 + $1.name.utf8.count
            }
            Self.listings.setObject(Snapshot(stamp, entries), forKey: path as NSString, cost: cost)
        }
    }

    static func read(
        _ directory: URL, session: FileScanSession, verifyInventory: Bool = false,
        cache: Cache? = nil, visit: (Entry) -> Void
    ) {
        let path = directory.path
        session.reading(path: path)
        let key = ScanPath.key(path)
        let flags = O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW_ANY
        var fd = open(key, flags)
        if fd < 0, errno == EINTR, session.isActive { fd = open(key, flags) }
        guard fd >= 0 else {
            let code = errno
            var info = stat()
            if (code == ELOOP || code == ENOTDIR), lstat(path, &info) == 0,
               info.st_mode & S_IFMT == S_IFLNK { return }
            session.recordFailure(path: path, error: NSError(domain: NSPOSIXErrorDomain, code: Int(code)))
            return
        }
        // A live install can change an owner listing or swap it for an
        // entirely new directory. Check the path as well as the opened fd.
        // Ordinary data roots (such as /tmp) can change constantly.
        var before = stat()
        if verifyInventory {
            guard fstat(fd, &before) == 0 else {
                let code = errno
                close(fd)
                session.recordFailure(path: path, error: NSError(domain: NSPOSIXErrorDomain, code: Int(code)))
                return
            }
        }
        defer {
            if verifyInventory, session.isActive {
                var after = stat()
                if lstat(key, &after) != 0 || before.st_dev != after.st_dev || before.st_ino != after.st_ino ||
                    before.st_ctimespec.tv_sec != after.st_ctimespec.tv_sec ||
                    before.st_ctimespec.tv_nsec != after.st_ctimespec.tv_nsec {
                    session.recordFailure(path: path, error: POSIXError(.EAGAIN))
                }
            }
        }
        // Reopen even on cache hits so a permission change can never be bypassed.
        var stamp = cache == nil ? nil : Stamp(fd)
        if let initial = stamp, let entries = cache?.lookup(path, stamp: initial) {
            defer { close(fd) }
            for (index, entry) in entries.enumerated() {
                guard session.isActive else { return }
                if index.isMultiple(of: 128) { session.reading(path: path) }
                visit(entry)
            }
            if Stamp(fd) != initial {
                session.recordFailure(path: path, error: POSIXError(.EAGAIN))
            }
            return
        }
        var entries: [Entry] = []
        guard let stream = fdopendir(fd) else {
            let code = errno
            close(fd)
            session.recordFailure(path: path, error: NSError(domain: NSPOSIXErrorDomain, code: Int(code)))
            return
        }
        defer { closedir(stream) }

        var scanned = 0
        while session.isActive {
            scanned += 1
            if scanned.isMultiple(of: 128) { session.reading(path: path) }
            errno = 0
            guard let entry = readdir(stream) else {
                let code = errno
                if code == EINTR { continue }
                if code != 0 {
                    session.recordFailure(path: path, error: NSError(domain: NSPOSIXErrorDomain, code: Int(code)))
                } else if let initial = stamp, session.isActive, Stamp(fd) == initial {
                    cache?.store(entries, path: path, stamp: initial)
                }
                return
            }
            var data = entry.pointee
            let length = Int(data.d_namlen)
            let name = withUnsafePointer(to: &data.d_name) { pointer in
                pointer.withMemoryRebound(to: CChar.self, capacity: length + 1) {
                    FileManager.default.string(withFileSystemRepresentation: $0, length: length)
                }
            }
            if name == "." || name == ".." || data.d_type == DT_LNK { continue }
            var isDirectory = data.d_type == DT_DIR
            if data.d_type == DT_UNKNOWN {
                let item = directory.appendingPathComponent(name, isDirectory: false)
                session.reading(path: item.path)
                var info = stat()
                var code: Int32
                repeat {
                    guard session.isActive else { return }
                    let status = fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW)
                    code = status == 0 ? 0 : errno
                } while code == EINTR
                session.reading(path: path)
                if code != 0 {
                    stamp = nil
                    session.recordFailure(path: item.path, error: NSError(domain: NSPOSIXErrorDomain, code: Int(code)))
                    continue
                }
                if info.st_mode & S_IFMT == S_IFLNK { continue }
                isDirectory = info.st_mode & S_IFMT == S_IFDIR
            }
            let item = Entry(name: name, isDirectory: isDirectory)
            visit(item)
            if stamp != nil {
                if entries.count < 4096 {
                    entries.append(item)
                } else {
                    stamp = nil
                    entries.removeAll()
                }
            }
        }
    }
}

// Fuzzy normalization is reserved for exclusion keywords and owner protection.
extension String {
    func pearFormat() -> String {
        // Optimized version: directly build result string without intermediate array
        var result = ""
        result.reserveCapacity(self.count) // Pre-allocate to avoid reallocation

        // Iterate unicode scalars and append alphanumerics directly
        for scalar in self.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                result.unicodeScalars.append(scalar)
            }
        }

        // Lowercase the result
        result = result.lowercased()

        // If the result is empty after processing, return the original string
        // to avoid false matches with empty string comparisons
        return result.isEmpty ? self : result
    }
}

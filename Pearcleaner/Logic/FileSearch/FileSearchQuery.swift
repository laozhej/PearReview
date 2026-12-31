// Personal Pear Review additions. Distributed under LICENSE.md.
import Foundation

/// Parse user input once per search. Most files can be rejected by name
/// before looking up their size, timestamps, tags or Finder comments.
struct FileSearchQuery {
    private var names: [(String, String) -> Bool] = []
    private var metadata: [(URLResourceValues, Bool) -> Bool] = []
    private var comments: [(String) -> Bool] = []
    private(set) var keys: Set<URLResourceKey> = [.totalFileSizeKey, .contentModificationDateKey]
    private let sensitive: Bool
    private let type: SearchType

    struct Invalid: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static func bytes(_ input: String, unit: Int64) -> Int64? {
        guard let value = Int64(input.trimmingCharacters(in: .whitespacesAndNewlines)),
              value >= 0, unit > 0 else { return nil }
        let (result, overflow) = value.multipliedReportingOverflow(by: unit)
        return overflow ? nil : result
    }

    init(_ filters: [FilterType], caseSensitive: Bool, searchType: SearchType,
         calendar: Calendar = .current) throws {
        sensitive = caseSensitive
        type = searchType
        func key(_ text: String) -> String { caseSensitive ? text : text.lowercased() }
        func tokens(_ text: String) -> [String] {
            text.split(separator: ",").map { key($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
                .filter { !$0.isEmpty }
        }
        for filter in filters {
            switch filter {
            case .name(let mode, let input):
                let pattern = key(input)
                switch mode {
                case .contains: names.append { text, _ in text.contains(pattern) }
                case .doesntContain: names.append { text, _ in !text.contains(pattern) }
                case .equals: names.append { text, _ in text == pattern }
                case .startsWith: names.append { text, _ in text.hasPrefix(pattern) }
                case .endsWith: names.append { text, _ in text.hasSuffix(pattern) }
                case .regex:
                    let regex = try NSRegularExpression(pattern: input, options: caseSensitive ? [] : [.caseInsensitive])
                    names.append { _, raw in regex.firstMatch(in: raw, range: NSRange(raw.startIndex..., in: raw)) != nil }
                }
            case .fileExtension(let mode, let input):
                let extensions = Set(tokens(input).map { String($0.drop(while: { $0 == "." })) }.filter { !$0.isEmpty })
                guard !extensions.isEmpty else { throw Invalid(message: String(localized: "Enter a file extension.")) }
                names.append { text, _ in
                    let matches = extensions.contains((text as NSString).pathExtension)
                    return mode == .includes ? matches : !matches
                }
            case .size(let mode, let value, let upper):
                if searchType == .foldersOnly {
                    throw Invalid(message: String(localized: "Size filters apply to files only."))
                }
                if mode == .between && (upper ?? -1) < value {
                    throw Invalid(message: String(localized: "The maximum size must be at least the minimum."))
                }
                metadata.append { values, directory in
                    guard !directory, let bytes = values.totalFileSize else { return false }
                    let size = Int64(bytes)
                    switch mode {
                    case .greaterThan: return size > value
                    case .lessThan: return size < value
                    case .between: return size >= value && size <= (upper ?? value)
                    case .equals: return size == value
                    }
                }
            case .date(let mode, let value, let end):
                let start = calendar.startOfDay(for: value)
                let created = [DateFilterType.createdBefore, .createdAfter, .createdBetween].contains(mode)
                if created { keys.insert(.creationDateKey) }
                let between = mode == .createdBetween || mode == .modifiedBetween
                let last = between ? end.map(calendar.startOfDay(for:)) : start
                guard let last, last >= start, let after = calendar.date(byAdding: .day, value: 1, to: last) else {
                    throw Invalid(message: String(localized: "The end date can’t be before the start date."))
                }
                metadata.append { values, _ in
                    guard let date = created ? values.creationDate : values.contentModificationDate else { return false }
                    switch mode {
                    case .createdBefore, .modifiedBefore: return date < start
                    case .createdAfter, .modifiedAfter: return date >= after
                    case .createdBetween, .modifiedBetween: return date >= start && date < after
                    }
                }
            case .kind(let mode):
                keys.formUnion([.isPackageKey, .isAliasFileKey])
                metadata.append { values, directory in
                    if values.isAliasFile == true { return mode == .alias }
                    switch mode {
                    case .file: return !directory && values.isPackage != true
                    case .folder: return directory && values.isPackage != true
                    case .package: return values.isPackage == true
                    case .alias: return false
                    }
                }
            case .tags(let mode, let input):
                keys.insert(.tagNamesKey)
                let tag = key(input.trimmingCharacters(in: .whitespacesAndNewlines))
                let requested = Set(tokens(input))
                guard !requested.isEmpty else { throw Invalid(message: String(localized: "Enter a tag.")) }
                metadata.append { values, _ in
                    let tags = Set((values.tagNames ?? []).map(key))
                    switch mode {
                    case .hasTag: return tags.contains(tag)
                    case .doesntHaveTag: return !tags.contains(tag)
                    case .hasAnyOfTags: return !tags.isDisjoint(with: requested)
                    case .hasAllOfTags: return requested.isSubset(of: tags)
                    }
                }
            case .comment(let mode, let input):
                let pattern = key(input)
                comments.append { text in
                    switch mode {
                    case .contains: return text.contains(pattern)
                    case .doesntContain: return !text.contains(pattern)
                    case .equals: return text == pattern
                    case .isEmpty: return text.isEmpty
                    }
                }
            }
        }
    }

    func accepts(_ name: String, directory: Bool) -> Bool {
        if type == .filesOnly && directory || type == .foldersOnly && !directory { return false }
        let folded = sensitive ? name : name.lowercased()
        return names.allSatisfy { $0(folded, name) }
    }

    func matches(_ values: URLResourceValues, directory: Bool, readComment: () throws -> String) rethrows -> Bool {
        guard metadata.allSatisfy({ $0(values, directory) }) else { return false }
        guard !comments.isEmpty else { return true }
        let comment = try readComment()
        let folded = sensitive ? comment : comment.lowercased()
        return comments.allSatisfy { $0(folded) }
    }
}

// Modified for the personal Pear Review build on 2026-12-29.
//
//  FileSearchModels.swift
//  Pearcleaner
//
//  Created by Alin Lupascu on 09/29/25.
//

import Foundation

struct FileSearchResult: Identifiable, Hashable, Equatable {
    let id: UUID
    let url: URL
    let name: String
    let type: String
    let size: Int64
    let dateModified: Date
    let isDirectory: Bool
    let identity: FileReviewIdentity?
    let isEditable: Bool

    init(id: UUID = UUID(), url: URL, name: String, type: String, size: Int64,
         dateModified: Date, isDirectory: Bool, identity: FileReviewIdentity?) {
        self.id = id
        self.url = url
        self.name = name
        self.type = type
        self.size = size
        self.dateModified = dateModified
        self.isDirectory = isDirectory
        self.identity = identity
        // Resolve this once on the worker. A fresh identity check is still
        // required at the point of a rename or a move.
        self.isEditable = identity?.locked == false && FileReviewSelection.canSelect(url)
    }

    static func == (lhs: FileSearchResult, rhs: FileSearchResult) -> Bool {
        return lhs.id == rhs.id &&
               lhs.url == rhs.url &&
               lhs.name == rhs.name &&
               lhs.type == rhs.type &&
               lhs.size == rhs.size
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(url)
        hasher.combine(name)
        hasher.combine(type)
    }
}

enum FilterType: Identifiable, Hashable {
    // Keep the quick name field separate from editable conditions. Submitting
    // again never appends a duplicate chip or modifies advanced filters.
    static func includingName(_ input: String, in filters: [FilterType]) -> [FilterType] {
        let query = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = FilterType.name(.contains, query)
        return query.isEmpty || filters.contains(name) ? filters : filters + [name]
    }

    case name(NameFilterType, String)
    case fileExtension(ExtensionFilterType, String)  // comma-separated extensions
    case size(SizeFilterType, Int64, Int64?)  // second param is max for "between"
    case date(DateFilterType, Date, Date?)  // second param is end date for "between"
    case kind(KindFilterType)
    case tags(TagFilterType, String)  // comma-separated tags
    case comment(CommentFilterType, String)

    var id: String {
        switch self {
        case .name(let type, let value):
            return "name_\(type.rawValue)_\(value)"
        case .fileExtension(let type, let value):
            return "extension_\(type.rawValue)_\(value)"
        case .size(let type, let value, let max):
            return "size_\(type.rawValue)_\(value)_\(max ?? 0)"
        case .date(let type, let value, let end):
            return "date_\(type.rawValue)_\(value.timeIntervalSince1970)_\(end?.timeIntervalSince1970 ?? 0)"
        case .kind(let type):
            return "kind_\(type.rawValue)"
        case .tags(let type, let value):
            return "tags_\(type.rawValue)_\(value)"
        case .comment(let type, let value):
            return "comment_\(type.rawValue)_\(value)"
        }
    }

    var displayText: String {
        switch self {
        case .name(let type, let value):
            return "\(type.displayName): \(value)"
        case .fileExtension(let type, let value):
            return "\(type.displayName): \(value)"
        case .size(let type, let value, let max):
            if let max = max, type == .between {
                return "\(type.displayName): \(formatBytes(value)) - \(formatBytes(max))"
            }
            return "\(type.displayName): \(formatBytes(value))"
        case .date(let type, let value, let end):
            let formatter = DateFormatter()
            formatter.dateStyle = .short
            if let end = end, type == .createdBetween || type == .modifiedBetween {
                return "\(type.displayName): \(formatter.string(from: value)) - \(formatter.string(from: end))"
            }
            return "\(type.displayName): \(formatter.string(from: value))"
        case .kind(let type):
            return type.displayName
        case .tags(let type, let value):
            return "\(type.displayName): \(value)"
        case .comment(let type, let value):
            return "\(type.displayName): \(value)"
        }
    }

    private func formatBytes(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowsNonnumericFormatting = false
        formatter.countStyle = .binary
        return formatter.string(fromByteCount: bytes)
    }
}

enum NameFilterType: String, CaseIterable {
    case contains
    case doesntContain
    case startsWith
    case endsWith
    case equals
    case regex

    var displayName: String {
        switch self {
        case .contains: return String(localized: "Name contains")
        case .doesntContain: return String(localized: "Name doesn't contain")
        case .startsWith: return String(localized: "Name starts with")
        case .endsWith: return String(localized: "Name ends with")
        case .equals: return String(localized: "Name equals")
        case .regex: return String(localized: "Name matches regex")
        }
    }
}

enum ExtensionFilterType: String, CaseIterable {
    case includes
    case excludes

    var displayName: String {
        switch self {
        case .includes: return String(localized: "Extension is")
        case .excludes: return String(localized: "Extension is not")
        }
    }
}

enum SizeFilterType: String, CaseIterable {
    case greaterThan
    case lessThan
    case between
    case equals

    var displayName: String {
        switch self {
        case .greaterThan: return String(localized: "Size greater than")
        case .lessThan: return String(localized: "Size less than")
        case .between: return String(localized: "Size between")
        case .equals: return String(localized: "Size equals")
        }
    }
}

enum DateFilterType: String, CaseIterable {
    case createdBefore
    case createdAfter
    case createdBetween
    case modifiedBefore
    case modifiedAfter
    case modifiedBetween

    var displayName: String {
        switch self {
        case .createdBefore: return String(localized: "Created before")
        case .createdAfter: return String(localized: "Created after")
        case .createdBetween: return String(localized: "Created between")
        case .modifiedBefore: return String(localized: "Modified before")
        case .modifiedAfter: return String(localized: "Modified after")
        case .modifiedBetween: return String(localized: "Modified between")
        }
    }
}

enum KindFilterType: String, CaseIterable {
    case file
    case folder
    case package
    case alias

    var displayName: String {
        switch self {
        case .file: return String(localized: "File")
        case .folder: return String(localized: "Folder")
        case .package: return String(localized: "Package")
        case .alias: return String(localized: "Alias")
        }
    }
}

enum SortColumn: String, CaseIterable {
    case name
    case type
    case size
    case dateModified
    case path

    var displayName: String {
        switch self {
        case .name: return String(localized: "Name")
        case .type: return String(localized: "Type")
        case .size: return String(localized: "Size")
        case .dateModified: return String(localized: "Date Modified")
        case .path: return String(localized: "Path")
        }
    }
}

enum SortOrder {
    case ascending
    case descending

    mutating func toggle() {
        self = self == .ascending ? .descending : .ascending
    }
}

enum TagFilterType: String, CaseIterable {
    case hasTag
    case hasAnyOfTags
    case hasAllOfTags
    case doesntHaveTag

    var displayName: String {
        switch self {
        case .hasTag: return String(localized: "Has tag")
        case .hasAnyOfTags: return String(localized: "Has any of tags")
        case .hasAllOfTags: return String(localized: "Has all of tags")
        case .doesntHaveTag: return String(localized: "Doesn't have tag")
        }
    }
}

enum CommentFilterType: String, CaseIterable {
    case contains
    case doesntContain
    case equals
    case isEmpty

    var displayName: String {
        switch self {
        case .contains: return String(localized: "Comment contains")
        case .doesntContain: return String(localized: "Comment doesn't contain")
        case .equals: return String(localized: "Comment equals")
        case .isEmpty: return String(localized: "Comment is empty")
        }
    }
}

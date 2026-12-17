import Foundation
import MTPDomain

enum BrowserSortKey: String, CaseIterable {
    case name
    case modified
    case size
    case kind
}

struct PaneItem: Equatable, Hashable {
    var id: UInt32
    var name: String
    var path: String
    var parentPath: String
    var isFolder: Bool
    var sizeBytes: Int64
    var modified: Date?
    var kindText: String

    init(
        id: UInt32 = 0,
        name: String,
        path: String,
        parentPath: String = "/",
        isFolder: Bool,
        sizeBytes: Int64 = 0,
        modified: Date? = nil,
        kindText: String
    ) {
        self.id = id
        self.name = name
        self.path = path
        self.parentPath = parentPath
        self.isFolder = isFolder
        self.sizeBytes = sizeBytes
        self.modified = modified
        self.kindText = kindText
    }

    init(entry: MTPEntry) {
        self.id = entry.id
        self.name = entry.name
        self.path = entry.path
        self.parentPath = entry.parentPath
        self.isFolder = entry.isFolder
        self.sizeBytes = entry.size
        self.modified = entry.modifiedDate
        self.kindText = FileIconProvider.shared.kindText(forName: entry.name, isFolder: entry.isFolder)
    }

    var sizeText: String {
        isFolder ? "—" : ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
    }

    var exactSizeText: String {
        guard !isFolder else { return "—" }
        let formatted = ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
        guard sizeBytes >= 1_000,
              let exact = ItemFormatting.decimalBytes.string(from: NSNumber(value: sizeBytes)) else {
            return formatted
        }
        return "\(formatted) (\(exact) bytes)"
    }

    /// Finder-style list-view relative date: "Today at 5:00 PM",
    /// "Yesterday at …", then month/day or full date for older items.
    var modifiedText: String {
        guard let modified else { return "—" }
        let calendar = Calendar.current
        let time = ItemFormatting.time.string(from: modified)
        if calendar.isDateInToday(modified) { return "Today at \(time)" }
        if calendar.isDateInYesterday(modified) { return "Yesterday at \(time)" }
        if calendar.component(.year, from: modified) == calendar.component(.year, from: Date()) {
            return "\(ItemFormatting.monthDay.string(from: modified)) at \(time)"
        }
        return "\(ItemFormatting.mediumDate.string(from: modified)) at \(time)"
    }

    var fullModifiedText: String {
        guard let modified else { return "—" }
        return ItemFormatting.fullDateTime.string(from: modified)
    }

    static func sortedFoldersFirst(
        _ items: [PaneItem],
        key: BrowserSortKey,
        ascending: Bool
    ) -> [PaneItem] {
        items.sorted { lhs, rhs in
            if lhs.isFolder != rhs.isFolder {
                return lhs.isFolder
            }
            var cmp: ComparisonResult
            switch key {
            case .name:
                cmp = lhs.name.localizedStandardCompare(rhs.name)
            case .size:
                if lhs.isFolder && rhs.isFolder {
                    cmp = lhs.name.localizedStandardCompare(rhs.name)
                } else {
                    cmp = lhs.sizeBytes < rhs.sizeBytes ? .orderedAscending
                        : (lhs.sizeBytes > rhs.sizeBytes ? .orderedDescending : .orderedSame)
                }
            case .modified:
                let lDate = lhs.modified ?? .distantPast
                let rDate = rhs.modified ?? .distantPast
                cmp = lDate.compare(rDate)
            case .kind:
                cmp = lhs.kindText.localizedStandardCompare(rhs.kindText)
            }
            if cmp == .orderedSame && key != .name {
                cmp = lhs.name.localizedStandardCompare(rhs.name)
            }
            return ascending ? cmp == .orderedAscending : cmp == .orderedDescending
        }
    }
}

enum ItemFormatting {
    static let time: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter
    }()

    static let monthDay: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("MMMd")
        return formatter
    }()

    static let mediumDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter
    }()

    static let fullDateTime: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    static let decimalBytes: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        return formatter
    }()
}

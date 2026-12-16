import Foundation

public enum ItemKind: String, CaseIterable, Sendable {
    case text, link, image, file, color

    public var label: String {
        switch self {
        case .text: "Metin"
        case .link: "Bağlantı"
        case .image: "Görsel"
        case .file: "Dosya"
        case .color: "Renk"
        }
    }

    public var symbol: String {
        switch self {
        case .text: "text.alignleft"
        case .link: "link"
        case .image: "photo"
        case .file: "doc"
        case .color: "paintpalette"
        }
    }
}

/// Panodaki tek bir veri gösterimi. `index`, çoklu pano öğelerinde (ör. birkaç dosya) hangi öğeye ait olduğunu söyler.
public struct Representation: Equatable, Codable, Sendable {
    public var index: Int
    public var type: String
    public var data: Data
    public init(index: Int, type: String, data: Data) {
        self.index = index
        self.type = type
        self.data = data
    }
}

public struct ClipItem: Identifiable, Equatable, Sendable {
    public var id: String
    public var kind: ItemKind
    /// Kullanıcının verdiği ad.
    public var title: String?
    /// Liste sorgularında kısaltılmış gelir; tamamı için `Store.fullText`.
    public var text: String
    public var charCount: Int
    public var appID: String?
    public var appName: String?
    public var created: Date
    public var hash: String
    public var boardID: String?
    public var position: Double
    public var width: Int
    public var height: Int
    public var linkTitle: String?
    public var ocr: String?
    /// Son değişikliğin milisaniye damgası; eşitlemede yenisi kazanır.
    public var version: Int64 = 0

    public init(id: String = UUID().uuidString, kind: ItemKind, title: String? = nil, text: String,
                appID: String? = nil, appName: String? = nil, created: Date = Date(), hash: String,
                boardID: String? = nil, position: Double = 0, width: Int = 0, height: Int = 0,
                linkTitle: String? = nil, ocr: String? = nil) {
        self.id = id
        self.kind = kind
        self.title = title
        self.text = text
        self.charCount = text.count
        self.appID = appID
        self.appName = appName
        self.created = created
        self.hash = hash
        self.boardID = boardID
        self.position = position
        self.width = width
        self.height = height
        self.linkTitle = linkTitle
        self.ocr = ocr
    }

    public var filePaths: [String] {
        kind == .file ? text.split(separator: "\n").map(String.init) : []
    }
}

public struct Board: Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var color: Int
    public var position: Double
    public var version: Int64 = 0
    /// Başkalarıyla paylaşılan panonun klasörüne yer imi. nil ise pano kişiseldir.
    public var folder: Data?
    public var isShared: Bool { folder != nil }
}

public enum DateRange: String, CaseIterable, Sendable {
    case today, yesterday, week, month

    public var label: String {
        switch self {
        case .today: "Bugün"
        case .yesterday: "Dün"
        case .week: "Son 7 gün"
        case .month: "Son 30 gün"
        }
    }

    public func bounds(now: Date = Date(), calendar: Calendar = .current) -> (Date, Date) {
        let today = calendar.startOfDay(for: now)
        func back(_ days: Int) -> Date { calendar.date(byAdding: .day, value: -days, to: today)! }
        switch self {
        case .today: return (today, .distantFuture)
        case .yesterday: return (back(1), today)
        case .week: return (back(6), .distantFuture)
        case .month: return (back(29), .distantFuture)
        }
    }
}

public struct Filter: Equatable, Sendable {
    public var query = ""
    public var kind: ItemKind?
    public var appID: String?
    public var date: DateRange?
    /// Yalnızca panolara sabitlenenler; geçmiş hiç taranmaz.
    public var pinnedOnly = false
    public init(query: String = "", kind: ItemKind? = nil, appID: String? = nil, date: DateRange? = nil) {
        self.query = query
        self.kind = kind
        self.appID = appID
        self.date = date
    }

    public var isEmpty: Bool {
        !pinnedOnly && kind == nil && appID == nil && date == nil && query.trimmingCharacters(in: .whitespaces).isEmpty
    }
}

/// Silinen bir öğeyi geri alabilmek için gereken her şey.
public struct ItemSnapshot: Sendable {
    public var item: ClipItem
    public var representations: [Representation]
    public var thumbnail: Data?
}

public extension String {
    /// Aramada büyük/küçük harf ve aksan farkını kaldırır; Türkçe ı/İ dahil.
    var searchFolded: String {
        folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .replacingOccurrences(of: "ı", with: "i")
    }
}

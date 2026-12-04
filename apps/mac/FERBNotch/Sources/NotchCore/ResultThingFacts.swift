import Foundation

/// The facts a result card carries for drawing it as the thing it is (APP-1192, the redesign's re.thing.*), beyond the
/// older card fields: the days a repeat runs, a booking's party, a letter's subject and first lines, a payment's purpose,
/// files moved, a comparison's table, a list, pictures, and whether FERB can take the thing back (Undo). Every one is
/// optional: a card from a daemon that doesn't send it draws without it, never with an invented value. The shapes are
/// the ones asked of the engine in the lab's contract (requests/results.md); all read tolerantly (APP-801).
public struct ResultThingFacts: Codable, Equatable {
    /// A repeat's week, Monday first (seven values).
    public var days: [Bool]?
    public var firstRun: String?
    /// The local time of day it runs ("HH:MM"), and a changed schedule's next run.
    public var at: String?
    public var nextRun: String?
    /// The worker's own words for a thing only it could say (e1's contract, 10): the line and the foot as written.
    public var detail: String?
    public var foot: String?
    public var held: Bool?
    // a file on this Mac (e1 4b)
    public var size: Int?
    public var pages: Int?
    public var folder: String?
    /// A calendar event's end.
    public var end: String?
    public var calendar: String?
    public var invited: [String]?
    // a booking (its place is the card's `place`)
    public var party: Int?
    public var under: String?
    public var distance: String?
    public var address: String?
    public var heldUntil: String?
    // what was sent
    public var subject: String?
    public var thread: Bool?
    public var firstLines: String?
    public var words: String?
    public var delivered: String?
    public var attachments: [Attachment]?
    public var open: String?
    public var outcome: String?
    public var said: String?
    public var number: String?
    public var note: String?
    // money
    public var purpose: String?
    public var receipt: String?
    public var arrives: String?
    public var reason: String?
    public var email: String?
    // files moved
    public var from: String?
    public var moved: Int?
    public var folders: [Folder]?
    // a comparison, a list
    public var columns: [String]?
    public var rows: [Row]?
    public var pick: Int?
    /// The comparison's pick by its column's name (e1 10: the table itself is the answer's own).
    public var pickName: String?
    public var items: [String]?
    // a link's page, pictures, a video
    public var url: String?
    public var summary: String?
    public var image: String?
    public var pictures: [Picture]?
    public var total: Int?
    public var places: Int?
    public var arriving: Bool?
    public var poster: String?
    public var length: String?
    /// "worker" when only the worker said it (e1 0): drawn the same.
    public var by: String?
    public var made: Bool?
    // Undo, and where the card belongs in its request
    public var undo: Undo?
    public var part: String?
    public var beforeEnd: Bool?

    public struct Attachment: Codable, Equatable {
        public var name: String
        public var kind: String?
        public var detail: String?
        public var path: String?
        public var size: Int?
        public var pages: Int?
    }

    public struct Folder: Codable, Equatable {
        public var name: String
        public var path: String?
        public var count: Int
        public var names: [String]
    }

    public struct Row: Codable, Equatable {
        public var label: String
        public var values: [String]
    }

    public struct Picture: Codable, Equatable {
        public var path: String
        public var site: String?
        public var url: String?
    }

    /// Whether FERB can take the thing back whole: on offer (`can`), taken back (`undone`, with what Undo did), or no
    /// longer whole (`gone`, with why).
    public struct Undo: Codable, Equatable {
        public var id: String
        public var state: String
        public var words: String?
        public var why: String?

        public init(id: String, state: String, words: String? = nil, why: String? = nil) {
            self.id = id; self.state = state; self.words = words; self.why = why
        }

        public init?(_ value: Any?) {
            guard let value = value as? [String: Any], let id = value["id"] as? String, !id.isEmpty else { return nil }
            self.init(id: id, state: value["state"] as? String ?? "can", words: Self.text(value["words"]),
                      why: Self.text(value["why"]))
        }

        static func text(_ value: Any?) -> String? { (value as? String).flatMap { $0.isEmpty ? nil : $0 } }
    }

    public init() {}

    /// From a card's JSON as the daemon sends it (snake_case keys).
    public init(_ value: [String: Any], type: String) {
        func text(_ key: String) -> String? { (value[key] as? String).flatMap { $0.isEmpty ? nil : $0 } }
        func number(_ key: String) -> Int? { (value[key] as? NSNumber).map(\.intValue) }
        func strings(_ key: String) -> [String]? { (value[key] as? [Any])?.compactMap { $0 as? String } }
        if let week = (value["days"] as? [Any])?.compactMap({ ($0 as? NSNumber)?.boolValue }), week.count == 7 { days = week }
        firstRun = text("first_run"); at = text("at"); nextRun = text("next_run")
        detail = text("detail"); foot = text("foot"); held = value["held"] as? Bool
        size = number("size"); pages = number("pages"); folder = text("folder")
        end = text("end"); calendar = text("calendar")
        invited = strings("invited")
        party = number("party"); under = text("under"); distance = text("distance"); address = text("address")
        heldUntil = text("held_until")
        subject = text("subject"); thread = value["thread"] as? Bool; firstLines = text("first_lines")
        self.words = text("words"); delivered = text("delivered"); open = text("open")
        attachments = (value["attachments"] as? [Any])?.compactMap { item -> Attachment? in
            guard let item = item as? [String: Any], let name = item["name"] as? String, !name.isEmpty else { return nil }
            return Attachment(name: name, kind: item["kind"] as? String, detail: item["detail"] as? String,
                              path: item["path"] as? String, size: (item["size"] as? NSNumber)?.intValue,
                              pages: (item["pages"] as? NSNumber)?.intValue)
        }
        outcome = text("outcome"); said = text("said"); self.number = text("number"); note = text("note")
        purpose = text("purpose"); receipt = text("receipt"); arrives = text("arrives"); reason = text("reason")
        email = text("email")
        from = text("from"); moved = number("moved")
        folders = (value["folders"] as? [Any])?.compactMap { item -> Folder? in
            guard let item = item as? [String: Any], let name = item["name"] as? String else { return nil }
            return Folder(name: name, path: item["path"] as? String, count: (item["count"] as? NSNumber)?.intValue ?? 0,
                          names: (item["names"] as? [Any])?.compactMap { $0 as? String } ?? [])
        }
        columns = strings("columns")
        rows = (value["rows"] as? [Any])?.compactMap { item -> Row? in
            guard let item = item as? [String: Any], let label = item["label"] as? String else { return nil }
            return Row(label: label, values: (item["values"] as? [Any])?.compactMap { $0 as? String } ?? [])
        }
        pick = number("pick"); pickName = text("pick")
        if type == "pictures" {
            pictures = (value["items"] as? [Any])?.compactMap { item -> Picture? in
                guard let item = item as? [String: Any], let path = item["path"] as? String, !path.isEmpty else { return nil }
                return Picture(path: path, site: item["site"] as? String, url: item["url"] as? String)
            }
        } else {
            items = strings("items")
        }
        url = text("url"); summary = text("summary"); image = text("image")
        total = number("total"); places = number("places"); arriving = value["arriving"] as? Bool
        poster = text("poster"); length = text("length"); by = text("by"); made = value["made"] as? Bool
        undo = Undo(value["undo"])
        part = text("part"); beforeEnd = value["before_end"] as? Bool
    }

    private enum CodingKeys: String, CodingKey {
        case days, firstRun, at, nextRun, detail, foot, held, size, pages, folder, pickName, end, calendar, invited, party, under, distance, address, heldUntil, subject, thread
        case firstLines, words, delivered, attachments, open, outcome, said, number, note, purpose, receipt, arrives
        case reason, email, from, moved, folders, columns, rows, pick, items, url, summary, image, pictures, total
        case places, arriving, poster, length, by, made, undo, part, beforeEnd
    }

    /// Read tolerantly (APP-801): a nested value that can't be read is left out, never the card.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func get<T: Decodable>(_ key: CodingKeys) -> T? { (try? c.decodeIfPresent(T.self, forKey: key)) ?? nil }
        days = get(.days); firstRun = get(.firstRun); at = get(.at); nextRun = get(.nextRun); detail = get(.detail)
        foot = get(.foot); held = get(.held); size = get(.size); pages = get(.pages); folder = get(.folder)
        pickName = get(.pickName); end = get(.end); calendar = get(.calendar)
        invited = get(.invited); party = get(.party); under = get(.under); distance = get(.distance)
        address = get(.address); heldUntil = get(.heldUntil); subject = get(.subject); thread = get(.thread)
        firstLines = get(.firstLines); words = get(.words); delivered = get(.delivered)
        attachments = get(.attachments); open = get(.open); outcome = get(.outcome); said = get(.said)
        number = get(.number); note = get(.note); purpose = get(.purpose); receipt = get(.receipt)
        arrives = get(.arrives); reason = get(.reason); email = get(.email); from = get(.from); moved = get(.moved)
        folders = get(.folders); columns = get(.columns); rows = get(.rows); pick = get(.pick); items = get(.items)
        url = get(.url); summary = get(.summary); image = get(.image); pictures = get(.pictures); total = get(.total)
        places = get(.places); arriving = get(.arriving); poster = get(.poster); length = get(.length); by = get(.by)
        made = get(.made); undo = get(.undo); part = get(.part); beforeEnd = get(.beforeEnd)
    }
}

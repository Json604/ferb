import Foundation

/// What a drag onto FERB may carry. APP-930 (owner, 2026-11-17) took files and folders, promised files (the
/// screenshot thumbnail after Command-Shift-4 or 5, Mail and Photos) and pictures with no file behind them (an image
/// dragged out of a browser or Preview); since the owner's redesign lab (APP-1192, and his decision that replaced
/// APP-930) words and web links dragged from another app are taken too, as things, as are a contact card and a colour
/// swatch. Structural facts about the pasteboard types, never their content (APP-931).
public enum FileDrop {
    /// The pasteboard type of a file or folder reference (`public.file-url`).
    public static let fileURLType = "public.file-url"
    /// The pasteboard types a file promise carries besides those AppKit lists at run time
    /// (`NSFilePromiseReceiver.readableDraggedTypes`): the legacy promise and the promised file's URL.
    public static let promiseTypes: Set<String> = [
        "com.apple.NSFilePromiseItemMetaData",
        "com.apple.pasteboard.promised-file-url",
        "com.apple.pasteboard.promised-file-content-type",
        "com.apple.pasteboard.promised-suggested-file-name",
        "Apple files promise pasteboard type",
    ]
    /// A web link's types.
    public static let linkTypes: Set<String> = ["public.url", "Apple URL pasteboard type"]
    /// Words: plain or with their own layout (the plain words are what is taken).
    public static let textTypes: Set<String> = ["public.utf8-plain-text", "NSStringPboardType", "public.utf16-plain-text",
                                                "public.rtf", "public.html"]
    /// A contact card (dragged out of Contacts).
    public static let contactType = "public.vcard"
    /// A colour swatch (the colour panel, a design app).
    public static let colourType = "com.apple.cocoa.pasteboard.color"

    /// How one dragged item reaches FERB.
    public enum Carried: Equatable {
        /// A file or folder already on disk: its path is attached.
        case file
        /// A file its source writes when asked: received into FERB's own folder, then attached.
        case promise
        /// A picture with no file: written as a PNG into FERB's own folder, then attached.
        case image
        /// A contact card with no file: written as a .vcf into FERB's own folder, then attached.
        case contact
        /// A colour swatch: its value, as words (`#2F6F5E`).
        case colour
        /// A web link: the link, as when pasted.
        case link
        /// Words: held as a thing, as a long paste is.
        case text
    }

    /// One item's way in, from its types; nil for anything FERB doesn't read. A promise wins over a file URL beside it
    /// (the screenshot thumbnail's file is the source's, not yet the owner's); a picture wins over the address an image
    /// dragged out of a page carries beside it; a link wins over a promise of a link file (Safari's .webloc).
    public static func carried(_ types: [String], promises: Set<String> = []) -> Carried? {
        let set = Set(types)
        let promised = !set.isDisjoint(with: promiseTypes.union(promises))
        let picture = !set.isDisjoint(with: ClipboardContent.imageTypes)
        if set.contains(fileURLType) && !promised { return .file }
        if !set.isDisjoint(with: linkTypes) && !picture { return .link }
        if set.contains(contactType) { return .contact }
        if promised { return .promise }
        if picture { return .image }
        if set.contains(colourType) { return .colour }
        return set.isDisjoint(with: textTypes) ? nil : .text
    }

    /// Whether a drag of these items (each item's pasteboard types) is all things FERB reads.
    public static func accepts(_ items: [[String]], promises: Set<String> = []) -> Bool {
        !items.isEmpty && items.allSatisfy { carried($0, promises: promises) != nil }
    }

    /// Whether every item is words or a link (or a colour): nothing on disk or to receive.
    public static func onlyWords(_ items: [[String]], promises: Set<String> = []) -> Bool {
        !items.isEmpty && items.allSatisfy { [.text, .link, .colour].contains(carried($0, promises: promises)) }
    }
}

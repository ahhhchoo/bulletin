import Foundation

/// Posts with a picture that haven't reached the server yet (no connection, a plane, the app closed mid-upload).
///
/// Each one is written to the phone before its upload starts and removed once the server has it, so nothing is lost:
/// the next time the board connects it puts them back on the board and tries again.
enum Outbox {
    /// Everything needed to rebuild the post and send it again. The picture's bytes sit next to it as files.
    struct Entry: Codable {
        var uid: String
        var month: String
        var day: Int
        var order: Int
        var id: UUID
        var kind: String              // photo, sticky, journal
        var text: String
        var title: String?
        var stickyColor: String
        var rotation: Double
        var isPromptAnswer: Bool
        var isClipped: Bool
        var addedLabel: String?
        var postedAt: Date
        var mediaKind: String?        // photo, gif
        var width: Int?
        var height: Int?
        var hash: String?
        var hasFeed: Bool?
    }

    private static var directory: URL {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("outbox", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    private static func folder(_ id: UUID) -> URL { directory.appendingPathComponent(id.uuidString, isDirectory: true) }

    /// Saves a post (and its picture) before it is sent.
    static func save(_ post: Post, uid: String, month: String, day: Int, order: Int) {
        guard let media = post.image?.media else { return }       // only posts with a new picture need keeping
        let dir = folder(post.id)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var entry = Entry(uid: uid, month: month, day: day, order: order, id: post.id, kind: "sticky", text: "",
                          stickyColor: post.stickyColor.rawValue, rotation: post.rotation,
                          isPromptAnswer: post.isPromptAnswer, isClipped: post.isClipped, addedLabel: post.addedLabel,
                          postedAt: post.postedAt, mediaKind: media.kind.rawValue, width: media.width, height: media.height,
                          hash: media.hash, hasFeed: media.feed != nil)
        switch post.kind {
        case .photo(let c): entry.kind = "photo"; entry.text = c
        case .sticky(let t): entry.kind = "sticky"; entry.text = t
        case .journal(let title, let body): entry.kind = "journal"; entry.text = body; entry.title = title
        }
        try? media.full.write(to: dir.appendingPathComponent("full"))
        try? media.thumb.write(to: dir.appendingPathComponent("thumb"))
        if let feed = media.feed { try? feed.write(to: dir.appendingPathComponent("feed")) }
        if let json = try? JSONEncoder().encode(entry) { try? json.write(to: dir.appendingPathComponent("post.json")) }
    }

    /// The server has it: forget the copy.
    static func remove(_ id: UUID) { try? FileManager.default.removeItem(at: folder(id)) }

    /// This person's posts still waiting to be sent, rebuilt, with their day and place in it.
    static func pending(uid: String) -> [(post: Post, month: String, day: Int, order: Int)] {
        let ids = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return ids.compactMap { name in
            let dir = directory.appendingPathComponent(name, isDirectory: true)
            guard let json = try? Data(contentsOf: dir.appendingPathComponent("post.json")),
                  let e = try? JSONDecoder().decode(Entry.self, from: json), e.uid == uid else { return nil }
            var post = Post(kind: .sticky(text: e.text), rotation: e.rotation)
            post.id = e.id
            switch e.kind {
            case "photo": post.kind = .photo(caption: e.text)
            case "journal": post.kind = .journal(title: e.title ?? "", body: e.text)
            default: break
            }
            post.stickyColor = StickyColor(rawValue: e.stickyColor) ?? .yellow
            post.isPromptAnswer = e.isPromptAnswer
            post.isClipped = e.isClipped
            post.addedLabel = e.addedLabel
            post.postedAt = e.postedAt
            if let kind = e.mediaKind.flatMap(ProcessedMedia.Kind.init(rawValue:)),
               let full = try? Data(contentsOf: dir.appendingPathComponent("full")),
               let thumb = try? Data(contentsOf: dir.appendingPathComponent("thumb")) {
                let feed = e.hasFeed == true ? try? Data(contentsOf: dir.appendingPathComponent("feed")) : nil
                let media = ProcessedMedia(kind: kind, full: full, thumb: thumb, feed: feed,
                                           width: e.width ?? 1, height: e.height ?? 1, hash: e.hash ?? e.id.uuidString)
                post.image = PostImage(media: media)
            }
            return (post, e.month, e.day, e.order)
        }
    }
}

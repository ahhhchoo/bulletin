import SwiftUI
import FirebaseFirestore

/// A note a friend left on a photo. It lives in the layer under the photo, never on the board itself.
struct PostNote: Identifiable, Hashable {
    let id = UUID()
    var by: String
    /// Their account. Nil for the made-up notes.
    var authorID: String?
    var text: String
    /// The owner's answer: one per note, one level deep.
    var reply: String?
    /// Left by you (when you are the visitor), so you can take it back.
    var mine = false
    /// Rewritten after it was stuck on.
    var edited = false
}

/// Friends' notes on photos, for your own board and for the boards you visit.
@Observable
final class NotesStore {
    private var byPost: [Post.ID: [PostNote]] = [:]
    private var seeded = false

    /// Notes from these people are not shown (set from the block list).
    var blocked: Set<String> = []

    func notes(_ post: Post.ID) -> [PostNote] { (byPost[post] ?? []).filter { !blocked.contains($0.authorID ?? $0.by) } }
    func count(_ post: Post.ID) -> Int { notes(post).count }

    // MARK: the server
    // `notes/{post}_{author}`: one note per person per photo, stored under whose board it is on.

    private var db: Firestore { Firestore.firestore() }
    @ObservationIgnored private var me: (uid: String, name: String)?
    /// Whose board a post you are visiting is on. Nil for your own and for the made-up boards.
    @ObservationIgnored var ownerOfPost: (Post.ID) -> String? = { _ in nil }
    /// Which posts' notes came from each board, so a reload can drop the ones that are gone.
    @ObservationIgnored private var loaded: [String: Set<Post.ID>] = [:]

    func connect(uid: String, name: String) { me = (uid, name) }

    func disconnect() {
        guard me != nil else { return }
        me = nil
        byPost = [:]
        loaded = [:]
    }

    /// Brings down every note on these people's boards.
    @MainActor
    func load(owners: [String]) async {
        guard let me else { return }
        for owner in owners {
            guard let snap = try? await db.collection("notes").whereField("ownerId", isEqualTo: owner).getDocuments() else { continue }
            var found: [Post.ID: [(Date, PostNote)]] = [:]
            for doc in snap.documents {
                let d = doc.data()
                guard d["tucked"] as? Bool != true, let post = (d["postId"] as? String).flatMap(UUID.init),
                      let author = d["authorId"] as? String, let text = d["text"] as? String else { continue }
                let note = PostNote(by: author == me.uid ? "You" : d["authorName"] as? String ?? "friend", authorID: author,
                                    text: text, reply: d["reply"] as? String, mine: author == me.uid, edited: d["edited"] as? Bool ?? false)
                found[post, default: []].append(((d["createdAt"] as? Timestamp)?.dateValue() ?? .now, note))
            }
            for post in loaded[owner] ?? [] { byPost[post] = nil }
            for (post, list) in found { byPost[post] = list.sorted { $0.0 < $1.0 }.map(\.1) }
            loaded[owner] = Set(found.keys)
        }
    }

    private func document(_ post: Post.ID, by author: String) -> DocumentReference {
        db.collection("notes").document("\(post.uuidString)_\(author)")
    }

    // MARK: writing

    /// One note per person per photo: writing again replaces yours.
    func addMine(_ text: String, to post: Post.ID) {
        var list = byPost[post] ?? []
        list.removeAll { $0.mine }
        list.append(PostNote(by: "You", authorID: me?.uid, text: text, mine: true))
        byPost[post] = list
        if let me, let owner = ownerOfPost(post) {
            loaded[owner, default: []].insert(post)
            document(post, by: me.uid).setData(["postId": post.uuidString, "ownerId": owner, "authorId": me.uid, "authorName": me.name,
                                                 "text": String(text.prefix(500)), "edited": false, "createdAt": FieldValue.serverTimestamp()])
        }
    }

    /// Rewrites the note you left; it keeps its place and says it was edited.
    func editMine(_ text: String, on post: Post.ID) {
        guard let i = byPost[post]?.firstIndex(where: \.mine) else { return }
        byPost[post]?[i].text = text
        byPost[post]?[i].edited = true
        if let author = byPost[post]?[i].authorID {
            document(post, by: author).updateData(["text": String(text.prefix(500)), "edited": true])
        }
    }

    func takeBack(on post: Post.ID) {
        if let author = byPost[post]?.first(where: \.mine)?.authorID { document(post, by: author).delete() }
        byPost[post]?.removeAll { $0.mine }
    }

    func reply(_ text: String, to note: PostNote.ID, on post: Post.ID) {
        guard let i = byPost[post]?.firstIndex(where: { $0.id == note }) else { return }
        byPost[post]?[i].reply = text
        if let author = byPost[post]?[i].authorID { document(post, by: author).updateData(["reply": String(text.prefix(500))]) }
    }

    /// Hidden from everyone, and the sender is not told.
    func tuck(_ note: PostNote.ID, on post: Post.ID) {
        if let author = byPost[post]?.first(where: { $0.id == note })?.authorID { document(post, by: author).updateData(["tucked": true]) }
        byPost[post]?.removeAll { $0.id == note }
    }

    /// Sample notes so there is something to look at until real ones exist.
    func seedIfNeeded(board: BoardStore, friends: FriendsStore) {
        guard !seeded else { return }
        seeded = true
        if let photo = board.days.flatMap(\.posts).first(where: { if case .photo = $0.kind { true } else { false } }) {
            byPost[photo.id] = [
                PostNote(by: "Liam", text: "that looks so good"),
                PostNote(by: "Emma", text: "where is this?? i need to go"),
                PostNote(by: "Noah", text: "save me one", reply: "thai place on 5th"),
                PostNote(by: "Ava", text: "omg the sauce"),
            ]
        }
        let samples: [[PostNote]] = [
            [PostNote(by: "Noah", text: "so cozy!!"), PostNote(by: "Mia", text: "i can smell this from here")],
            [PostNote(by: "Zoe", text: "jealous")],
            [PostNote(by: "Leo", text: "recipe please"), PostNote(by: "Sophia", text: "take me next time"), PostNote(by: "Lucas", text: "dinner of the year")],
        ]
        for (f, notes) in zip(friends.friends.prefix(3), samples) {
            if let photo = friends.boards[f.id]?.first?.posts.first { byPost[photo.id] = notes }
        }
    }
}

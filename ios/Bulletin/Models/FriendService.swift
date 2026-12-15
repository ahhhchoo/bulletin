import UIKit
import FirebaseFirestore
import FirebaseStorage

/// Guest lists on the server, and finding people.
///
/// - `guests/{owner}_{guest}`: the guest may see the owner's bulletin. One-way.
/// - `slots/{owner}_{0..9}`: the owner's ten places. A guest takes a free one, which is what caps the list.
///
/// The rules are in `backend/firestore.rules`.
@Observable
final class FriendService {
    /// One line of a guest list, from either side.
    struct Entry {
        var owner: String
        var guest: String
        var slot: Int
    }

    struct Profile {
        var username: String
        var photo: UIImage?
    }

    enum FriendError: LocalizedError {
        case notFound, yourself, full, refused
        var errorDescription: String? {
            switch self {
            case .notFound: "No one has that username."
            case .yourself: "That’s you."
            case .full: "Your list is full. Take someone off first."
            case .refused: "Couldn’t add them. Try again."
            }
        }
    }

    private var db: Firestore { Firestore.firestore() }

    /// People on `uid`'s list.
    func guests(of uid: String) async throws -> [Entry] {
        try await entries(db.collection("guests").whereField("ownerId", isEqualTo: uid))
    }

    /// Lists `uid` is on: the boards they can see.
    func hosts(of uid: String) async throws -> [Entry] {
        try await entries(db.collection("guests").whereField("guestId", isEqualTo: uid))
    }

    private func entries(_ query: Query) async throws -> [Entry] {
        try await query.getDocuments().documents.compactMap { doc in
            let d = doc.data()
            guard let owner = d["ownerId"] as? String, let guest = d["guestId"] as? String else { return nil }
            return Entry(owner: owner, guest: guest, slot: d["slot"] as? Int ?? 0)
        }
    }

    /// Who has this exact username, if anyone.
    func find(username: String) async throws -> String? {
        let name = username.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().replacingOccurrences(of: "@", with: "")
        guard name.range(of: "^[a-z0-9_]{3,20}$", options: .regularExpression) != nil else { return nil }
        return try await db.collection("usernames").document(name).getDocument().data()?["uid"] as? String
    }

    func profile(uid: String) async -> Profile? {
        guard let data = try? await db.collection("profiles").document(uid).getDocument().data(),
              let username = data["username"] as? String else { return nil }
        var photo: UIImage?
        if let path = data["photoPath"] as? String, let bytes = try? await MediaCache.shared.data(path: path) {
            photo = UIImage(data: bytes)
        }
        return Profile(username: username, photo: photo)
    }

    /// Puts someone on your list, in the first free place. From this month on they can see your bulletin.
    func add(_ guest: String, to owner: String) async throws {
        let taken = Set(try await guests(of: owner).map(\.slot))
        guard let slot = (0..<FriendsStore.guestCap).first(where: { !taken.contains($0) }) else { throw FriendError.full }
        let batch = db.batch()
        batch.setData(["ownerId": owner, "guestId": guest], forDocument: db.collection("slots").document("\(owner)_\(slot)"))
        batch.setData(["ownerId": owner, "guestId": guest, "slot": slot, "since": BoardCalendar.format("yyyy-MM", Date()),
                       "createdAt": FieldValue.serverTimestamp()],
                      forDocument: db.collection("guests").document("\(owner)_\(guest)"))
        do { try await batch.commit() } catch { throw FriendError.refused }
    }

    /// Ends one line of a list. Either of the two people can.
    func remove(_ entry: Entry) async throws {
        let batch = db.batch()
        batch.deleteDocument(db.collection("guests").document("\(entry.owner)_\(entry.guest)"))
        batch.deleteDocument(db.collection("slots").document("\(entry.owner)_\(entry.slot)"))
        try await batch.commit()
    }

    /// What someone is into this month, if they said.
    func into(uid: String, month: String) async -> String {
        (try? await db.collection("boards").document("\(uid)_\(month)").getDocument().data()?["into"] as? String) ?? ""
    }
}

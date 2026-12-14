import Foundation
import FirebaseFirestore
import FirebaseStorage

/// Deleting an account, and the safety actions (report and block).
@Observable
final class AccountService {
    private var db: Firestore { Firestore.firestore() }

    // MARK: delete

    /// Removes everything this person has on the server except reports they sent. The caller must have just
    /// re-confirmed who they are, and deletes the sign-in itself afterwards. Safe to run again if it stops halfway.
    func deleteEverything(uid: String) async throws {
        // boards go first: if the server refuses (rules not deployed), nothing else has been touched yet
        try await deleteAll(db.collection("boards").whereField("ownerId", isEqualTo: uid))
        try await deleteAll(db.collection("posts").whereField("ownerId", isEqualTo: uid))
        // everything in their two picture folders, including any file no post points at any more
        for folder in ["posts/\(uid)", "avatars/\(uid)"] {
            for file in try await Storage.storage().reference(withPath: folder).listAll().items {
                try await file.delete()
            }
        }
        // notes you left, and notes left for you
        for field in ["authorId", "ownerId"] {
            try await deleteAll(db.collection("notes").whereField(field, isEqualTo: uid))
        }
        // off everyone's lists, and everyone off theirs
        for field in ["ownerId", "guestId"] {
            try await deleteAll(db.collection("guests").whereField(field, isEqualTo: uid))
            try await deleteAll(db.collection("slots").whereField(field, isEqualTo: uid))
        }
        try await deleteAll(db.collection("users").document(uid).collection("blocks"))
        try await deleteAll(db.collection("usernames").whereField("uid", isEqualTo: uid))
        try await db.collection("profiles").document(uid).delete()
        try await db.collection("users").document(uid).delete()
    }

    private func deleteAll(_ query: Query) async throws {
        // from the server, not the phone's cache, so nothing is missed
        for doc in try await query.getDocuments(source: .server).documents {
            try await doc.reference.delete()
        }
    }

    /// Signing out: forgets who was here, but keeps posts still waiting to be sent (they are tagged with their
    /// owner and go up the next time that person signs in) and the tips already seen.
    static func forgetProfile() {
        let defaults = UserDefaults.standard
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("profile.") || key == "introDone" {
            defaults.removeObject(forKey: key)
        }
        let files = FileManager.default
        let caches = files.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let documents = files.urls(for: .documentDirectory, in: .userDomainMask)[0]
        for url in [caches.appendingPathComponent("media"), documents.appendingPathComponent("profile.jpg")] {
            try? files.removeItem(at: url)
        }
    }

    /// Forgets everything kept on this phone.
    static func wipeDevice() {
        let files = FileManager.default
        if let bundle = Bundle.main.bundleIdentifier { UserDefaults.standard.removePersistentDomain(forName: bundle) }
        let support = files.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let caches = files.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let documents = files.urls(for: .documentDirectory, in: .userDomainMask)[0]
        for url in [support.appendingPathComponent("outbox"), caches.appendingPathComponent("media"),
                    documents.appendingPathComponent("profile.jpg")] {
            try? files.removeItem(at: url)
        }
    }

    // MARK: report and block

    /// Reports are write-only from the app; they are read in the Firebase console.
    func report(uid: String, person: String, postID: String?, reason: String) async throws {
        var data: [String: Any] = ["reporterId": uid, "person": person, "reason": reason,
                                   "createdAt": FieldValue.serverTimestamp()]
        if let postID { data["postId"] = postID }
        try await db.collection("reports").document().setData(data)
    }

    func block(uid: String, person: String, name: String) async throws {
        try await db.collection("users").document(uid).collection("blocks").document(person)
            .setData(["createdAt": FieldValue.serverTimestamp(), "name": name])
    }

    func unblock(uid: String, person: String) async throws {
        try await db.collection("users").document(uid).collection("blocks").document(person).delete()
    }

    /// Who is blocked: their key, and the name to show for it.
    func blocked(uid: String) async throws -> [String: String] {
        let snap = try await db.collection("users").document(uid).collection("blocks").getDocuments()
        return Dictionary(uniqueKeysWithValues: snap.documents.map { ($0.documentID, $0.data()["name"] as? String ?? $0.documentID) })
    }
}

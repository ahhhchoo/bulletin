import SwiftUI

/// Deleting your account: what goes, a code to your phone to prove it is you, then it is gone.
struct DeleteAccountView: View {
    /// Called once everything is deleted.
    let onDeleted: () -> Void
    @Environment(AuthService.self) private var auth
    @Environment(AccountService.self) private var account
    @Environment(BoardStore.self) private var board
    @Environment(\.dismiss) private var dismiss

    @State private var code = ""
    @State private var codeSent = false
    @State private var working = false
    @State private var problem: String?
    @FocusState private var focused: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color("Paper").ignoresSafeArea()
            VStack(alignment: .leading, spacing: 14) {
                Text("Delete your account?").font(.system(size: 28, weight: .heavy)).tracking(-0.6)
                Text("Your profile, username, posts, photos and every month on your shelf will be permanently deleted. This can’t be undone.")
                    .font(.system(size: 15)).foregroundStyle(.black.opacity(0.6))
                if auth.uid == nil {
                    Text("Sign in first, so we know the account is yours.").font(.system(size: 15, weight: .semibold))
                } else if codeSent {
                    TextField("6-digit code", text: $code)
                        .keyboardType(.numberPad).textContentType(.oneTimeCode)
                        .font(.system(size: 22, weight: .semibold))
                        .focused($focused)
                        .padding(16)
                        .background(.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .padding(.top, 8)
                } else {
                    Text("We’ll text a code to your number to check it’s you.")
                        .font(.system(size: 15)).foregroundStyle(.black.opacity(0.6))
                }
                if let problem { Text(problem).font(.system(size: 14)).foregroundStyle(.red) }
            }
            .padding(.horizontal, 27).padding(.top, 76)

            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).foregroundStyle(.black)
                    .frame(width: 36, height: 36).background(.white, in: Circle())
                    .overlay(Circle().strokeBorder(.black.opacity(0.12), lineWidth: 1))
            }
            .buttonStyle(PressableStyle())
            .accessibilityLabel("Close")
            .padding(.leading, 22).padding(.top, 10)
            .disabled(working)
        }
        .safeAreaInset(edge: .bottom) {
            Button { codeSent ? confirm() : send() } label: {
                Group {
                    if working { ProgressView().tint(.white) }
                    else { Text(codeSent ? "Delete my account" : "Text me a code") }
                }
                .font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                .frame(maxWidth: .infinity).frame(height: 54)
                .background(.red, in: Capsule())
            }
            .buttonStyle(PressableStyle())
            .disabled(disabled)
            .opacity(disabled ? 0.35 : 1)
            .padding(.horizontal, 27).padding(.bottom, 12)
        }
        .interactiveDismissDisabled(working)
    }

    private var disabled: Bool { working || auth.uid == nil || (codeSent && code.count < 6) }

    private func send() {
        working = true; problem = nil
        Task {
            defer { working = false }
            do {
                try await auth.sendReauthCode()
                codeSent = true; focused = true
            } catch { problem = error.localizedDescription }
        }
    }

    private func confirm() {
        guard let uid = auth.uid else { return }
        working = true; problem = nil
        Task {
            defer { working = false }
            do {
                try await auth.reauthenticate(code: code)
                board.disconnect()       // nothing should be saving while we delete
                try await account.deleteEverything(uid: uid)
                try await auth.deleteUser()
                onDeleted()
            } catch {
                problem = "Couldn’t finish deleting. \(error.localizedDescription) You can try again."
            }
        }
    }
}

/// The people you have blocked, with a way to let them back.
struct BlockedListView: View {
    @Environment(FriendsStore.self) private var friends
    @Environment(AccountService.self) private var account
    @Environment(AuthService.self) private var auth
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if friends.blocked.isEmpty {
                    Text("You haven’t blocked anyone.").foregroundStyle(.secondary)
                }
                ForEach(friends.blocked.sorted(), id: \.self) { person in
                    HStack {
                        Text(friends.blockedNames[person] ?? person)
                        Spacer()
                        Button("Unblock") {
                            friends.unblock(person)
                            if let uid = auth.uid { Task { try? await account.unblock(uid: uid, person: person) } }
                        }
                        .buttonStyle(.borderless)
                    }
                }
            }
            .navigationTitle("Blocked")
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}

/// The "…" on a friend's board or post: report it, or block them.
struct SafetyMenu: View {
    /// Their key (account id, or name for the made-up friends) and the name to show.
    let person: String
    let name: String
    var postID: String?
    var tint = Color.black
    var onBlocked: () -> Void
    @Environment(FriendsStore.self) private var friends
    @Environment(AccountService.self) private var account
    @Environment(AuthService.self) private var auth

    @State private var reporting = false
    @State private var confirmingBlock = false
    @State private var result: String?

    private static let reasons = ["Harassment or bullying", "Hate speech", "Nudity or sexual content",
                                  "Violence or something dangerous", "Spam or pretending to be someone", "Something else"]

    var body: some View {
        Menu {
            Button(postID == nil ? "Report \(name)" : "Report this post", systemImage: "flag") { reporting = true }
            Button("Block \(name)", systemImage: "hand.raised", role: .destructive) { confirmingBlock = true }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 17)).foregroundStyle(tint)
                .frame(width: 40, height: 40).contentShape(.rect)
        }
        .accessibilityLabel("Report or block")
        .confirmationDialog("What’s wrong?", isPresented: $reporting, titleVisibility: .visible) {
            ForEach(Self.reasons, id: \.self) { reason in Button(reason) { send(reason) } }
        }
        .alert("Block \(name)?", isPresented: $confirmingBlock) {
            Button("Cancel", role: .cancel) {}
            Button("Block", role: .destructive) { block() }
        } message: {
            Text("You won’t see their board or notes, and they come off your guest list. They aren’t told.")
        }
        .alert(result ?? "", isPresented: Binding(get: { result != nil }, set: { if !$0 { result = nil } })) {
            Button("OK", role: .cancel) {}
        }
    }

    private func send(_ reason: String) {
        guard let uid = auth.uid else { result = "Sign in to send a report."; return }
        Task {
            do {
                try await account.report(uid: uid, person: person, postID: postID, reason: reason)
                result = "Thanks. We’ll review it within 24 hours."
            } catch { result = "Couldn’t send the report. Try again." }
        }
    }

    private func block() {
        friends.blockedNames[person] = name
        friends.block(person)
        if let uid = auth.uid { Task { try? await account.block(uid: uid, person: person, name: name) } }
        onBlocked()
    }
}

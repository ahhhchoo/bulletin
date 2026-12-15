import SwiftUI

@main
struct BulletinApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var store: BoardStore
    @State private var friends: FriendsStore
    @State private var stickers = StickerStore()
    @State private var notes = NotesStore()
    @State private var profile = ProfileStore()
    @State private var tips = TipsStore()
    @State private var shelf: ShelfStore
    @State private var postService = PostService()
    @State private var auth = AuthService()
    @State private var profileService = ProfileService()
    @State private var accountService = AccountService()

    @AppStorage("introDone") private var introDone = false
    @State private var showIntro: Bool
    @State private var signUp: SignUpMethod?

    init() {
        // Someone who has already signed up opens straight to their own (empty until it loads) board, not the sample one.
        let board = BoardStore(), shelfStore = ShelfStore()
        var friendsStore = FriendsStore()
        if UserDefaults.standard.bool(forKey: "introDone") {
            board.startFresh(); friendsStore.startFresh(); shelfStore.startFresh()
        }
        #if DEBUG
        // -sampleFriends keeps the made-up friends, to try the friends screens
        if CommandLine.arguments.contains("-sampleFriends") { friendsStore = FriendsStore() }
        #endif
        _store = State(initialValue: board)
        _friends = State(initialValue: friendsStore)
        _shelf = State(initialValue: shelfStore)
        Typo.registerFonts()
        #if DEBUG
        // like the real app, the intro shows until you have signed up. Launch with -intro to see it anyway, or
        // -skipIntro to go straight to the board.
        let args = CommandLine.arguments
        _showIntro = State(initialValue: args.contains("-intro")
                           || (!args.contains("-skipIntro") && !UserDefaults.standard.bool(forKey: "introDone")))
        // launch with -signUp (or -signUpApple) to open sign-up directly
        if CommandLine.arguments.contains("-signUp") { _signUp = State(initialValue: .phone) }
        if CommandLine.arguments.contains("-signUpApple") { _signUp = State(initialValue: .apple) }
        #else
        _showIntro = State(initialValue: !UserDefaults.standard.bool(forKey: "introDone"))
        #endif
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                RootTabView()
                    .environment(store)
                    .environment(friends)
                    .environment(stickers)
                    .environment(notes)
                    .environment(profile)
                    .environment(tips)
                    .environment(shelf)
                    .environment(auth)
                    .environment(profileService)
                    .environment(postService)
                    .environment(accountService)
                if showIntro {
                    IntroView { method in
                        withAnimation(.easeOut(duration: 0.35)) { signUp = method }
                    }
                    .transition(.opacity)
                    .zIndex(1)
                }
                if let method = signUp {
                    SignUpView(method: method) {
                        withAnimation(.easeOut(duration: 0.3)) { signUp = nil }
                    } onFinish: { returning in
                        introDone = true
                        // clear the sample board; the signed-in person's own board then loads from the server
                        store.startFresh()
                        friends.startFresh()
                        shelf.startFresh()
                        withAnimation(.easeOut(duration: 0.5)) { showIntro = false; signUp = nil }
                        if !returning { tips.begin() }      // the first-minutes tips are for new accounts only
                    }
                    .environment(profile)
                    .environment(auth)
                    .environment(profileService)
                    .transition(.opacity)
                    .zIndex(2)
                }
            }
            // signed up before but not signed in on this phone any more: back to the phone number, which brings the
            // account (and its posts) back
            .onChange(of: auth.needsSignIn) { _, needed in
                if needed && signUp == nil { withAnimation(.easeOut(duration: 0.3)) { signUp = .phone } }
            }
            // signed out, or the account was deleted: back to the very beginning
            .onChange(of: auth.leftCount) {
                introDone = false
                signUp = nil
                withAnimation(.easeOut(duration: 0.35)) { showIntro = true }
            }
            #if DEBUG
            // launch with -crop to open the crop screen straight away, on the sample photo
            .fullScreenCover(isPresented: .constant(CommandLine.arguments.contains("-crop"))) {
                if let image = SamplePhotos.onboarding?.uiImage {
                    PhotoCropView(image: image, onCancel: {}, onDone: { _ in })
                }
            }
            #endif
            .preferredColorScheme(.light) // designs are light-only for now
            #if DEBUG
            .task {
                // -tips starts the tips on the board; -tipNote shows the notifications question a few seconds later
                if CommandLine.arguments.contains("-tips") { store.startFresh(); friends.startFresh(); shelf.startFresh(); tips.begin() }
                if CommandLine.arguments.contains("-emptyShelf") { shelf.startFresh() }
                if CommandLine.arguments.contains("-tipInvite") { store.startFresh(); tips.debugShow(.invite) }
                if CommandLine.arguments.contains("-tipNote") {
                    try? await Task.sleep(for: .seconds(2.5))
                    tips.noteArrived(by: "Maya")
                }
            }
            #endif
        }
    }
}

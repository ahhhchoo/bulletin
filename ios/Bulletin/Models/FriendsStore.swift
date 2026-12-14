import SwiftUI

struct Friend: Identifiable, Hashable {
    var id = UUID()
    /// Their account. Nil for the made-up friends (designs and demo mode).
    var uid: String?
    var photo: UIImage?
    var name: String
    /// Their board has something you haven't seen. Cleared once you've been through the queue.
    var hasNew: Bool
    /// What the queue shows for them (placeholder until the visiting screen is designed).
    var latest: String
    /// Their "currently into", shown on the card at the top of their board.
    var into = "pumpkin spice late"
    /// How they answered this month's prompt. (Everyone gets the same prompt; the app writes it.)
    var answer: PromptAnswer = .text("")
    /// When they last posted: shown under their block on the Friends tab.
    var lastPosted = Date()
    /// Stand-in for their profile picture until pictures exist: a soft color, picked by name.
    var color: Color { Friend.palette[colorIndex % Friend.palette.count] }
    var colorIndex: Int { Friend.names.firstIndex(of: name) ?? Friend.colorIndex(for: uid ?? name) }
    /// What blocking and reporting know them by.
    var key: String { uid ?? name }
    static func colorIndex(for text: String) -> Int { text.unicodeScalars.reduce(0) { $0 &+ Int($1.value) } % palette.count }
}

/// The three ways to answer the monthly prompt: write something, add a photo, or pick a post that is already on your board.
enum PromptAnswer: Hashable {
    case text(String)
    case photo(caption: String)
    case existing
}

extension Friend {
    static let palette: [Color] = [
        Color(red: 0.68, green: 0.88, blue: 0.81),  // mint
        Color(red: 0.98, green: 0.80, blue: 0.84),  // blush
        Color(red: 0.80, green: 0.86, blue: 0.98),  // sky
        Color(red: 0.99, green: 0.90, blue: 0.67),  // butter
        Color(red: 0.86, green: 0.80, blue: 0.97),  // lilac
        Color(red: 0.99, green: 0.83, blue: 0.70),  // peach
    ]
    static let names = ["Maya","Liam","Noah","Emma","Olivia","Ethan","Ava","Sophia","Mia","Lucas","Zoe","Leo"]
    /// Color for the nth person (used where only a count is known, like guest list slots).
    static func color(at i: Int) -> Color { palette[i % palette.count] }
}

/// Friends tab state: people who put you on their list, your own guest list, and the doorbell queue.
@Observable
final class FriendsStore {
    static let guestCap = 10

    var friends: [Friend] = [
        Friend(name: "Maya", hasNew: true, latest: "sunday at the lake", into: "sunday swims", answer: .text("my cat asleep in a sunbeam")),
        Friend(name: "Liam", hasNew: true, latest: "new haircut!!", into: "sourdough", answer: .photo(caption: "tiny dog!")),
        Friend(name: "Noah", hasNew: false, latest: "", into: "film cameras", answer: .existing),
        Friend(name: "Emma", hasNew: true, latest: "made soup for everyone", into: "soup season", answer: .text("dad’s terrible puns")),
        Friend(name: "Olivia", hasNew: false, latest: "", into: "matcha everything", answer: .photo(caption: "sis called")),
        Friend(name: "Ethan", hasNew: false, latest: "", into: "trail running", answer: .existing),
        Friend(name: "Ava", hasNew: true, latest: "finally finished the book", into: "pottery class", answer: .text("a library book with notes in it")),
        Friend(name: "Sophia", hasNew: false, latest: "", into: "zines", answer: .photo(caption: "it bloomed")),
        Friend(name: "Mia", hasNew: false, latest: "", into: "pumpkin spice latte", answer: .existing),
        Friend(name: "Lucas", hasNew: false, latest: "", into: "synth music", answer: .text("a really good sandwich")),
        Friend(name: "Zoe", hasNew: false, latest: "", into: "thrifting", answer: .photo(caption: "kitchen disco")),
        Friend(name: "Leo", hasNew: false, latest: "", into: "board games", answer: .existing),
    ]

    /// The people on your guest list (they can see your bulletin).
    var guests: [Guest] = (0..<8).map { Guest(name: Friend.names[$0 % Friend.names.count], colorIndex: $0) }
    var guestCount: Int { guests.count }
    /// Someone who put you on their list and hasn't been answered. Nil once added or skipped.
    var addBack: Friend?  = Friend(name: "Maya", hasNew: false, latest: "", into: "sunday swims", answer: .text("my cat asleep in a sunbeam"))

    /// What happened since you last looked: notes on your photos, replies to your notes. Shown on the Guests page.
    var activity: [Activity] = {
        let now = Date()
        return [
            Activity(who: "Liam", text: "left a note on your photo", when: now.addingTimeInterval(-3_000), unread: true),
            Activity(who: "Maya", text: "replied to your note on her photo", when: now.addingTimeInterval(-9_500), unread: true),
            Activity(who: "Emma", text: "left a note on your photo", when: now.addingTimeInterval(-21_000), unread: true),
            Activity(who: "Noah", text: "replied to your note on his photo", when: now.addingTimeInterval(-100_000), unread: false),
            Activity(who: "Ava", text: "left a note on your photo", when: now.addingTimeInterval(-190_000), unread: false),
        ]
    }()
    var unreadActivity: Int { activity.filter(\.unread).count }
    /// The dot on the person button: a request waiting, or activity you have not seen.
    var needsAttention: Bool { addBack != nil || unreadActivity > 0 }
    /// What a new person sees: nobody yet. The sample friends are only for the designs.
    func startFresh() {
        friends = []
        guests = []
        addBack = nil
        activity = []
        blocked = []
    }

    // MARK: the server

    /// Set once signed in: from then on the lists and boards are real ones.
    @ObservationIgnored private var server: (uid: String, friends: FriendService, posts: PostService)?
    @ObservationIgnored private var guestEntries: [String: FriendService.Entry] = [:]
    /// My places on their lists, so blocking can take me off.
    @ObservationIgnored private var hostEntries: [String: FriendService.Entry] = [:]
    /// What went wrong with the last add, to show under the field.
    var addError: String?
    /// Names for the blocked list, by key.
    var blockedNames: [String: String] = [:]
    var isConnected: Bool { server != nil }
    /// The account whose board a post is on, for a real friend's post.
    func owner(of post: Post.ID) -> String? {
        friends.first { boards[$0.id]?.contains { day in day.posts.contains { $0.id == post } } == true }?.uid
    }

    @MainActor
    func connect(uid: String, friends: FriendService, posts: PostService) async {
        // drop the made-up people, keeping the block list (it loads separately) and demo mode's friends
        if server?.uid != uid {
            if !isDemo { self.friends = []; boards = [:] }
            guests = []; addBack = nil; activity = []
        }
        server = (uid, friends, posts)
        await refresh()
    }

    func disconnect() {
        guard server != nil else { return }
        server = nil
        guestEntries = [:]
        hostEntries = [:]
        startFresh()
    }

    /// Brings down both lists and this month's boards of the people who have you on theirs. Failures (offline, rules
    /// not deployed yet) leave what is already showing.
    @MainActor
    func refresh() async {
        guard let server else { return }
        guard let mine = try? await server.friends.guests(of: server.uid),
              let theirs = try? await server.friends.hosts(of: server.uid) else { return }
        let month = BoardCalendar.format("yyyy-MM", Date())

        var profiles: [String: FriendService.Profile] = [:]
        for id in Set(mine.map(\.guest) + theirs.map(\.owner)) { profiles[id] = await server.friends.profile(uid: id) }

        var people: [Friend] = [], theirBoards: [Friend.ID: [BoardDay]] = [:]
        for entry in theirs {
            guard let profile = profiles[entry.owner] else { continue }
            let loaded = (try? await server.posts.loadDays(uid: entry.owner, month: month)) ?? []
            let days = await server.posts.withThumbnails(loaded)
            let latest = days.flatMap(\.posts).map(\.postedAt).max()
            var friend = Friend(name: profile.username, hasNew: latest.map { $0 > lastSeen(entry.owner) } ?? false, latest: "",
                                into: await server.friends.into(uid: entry.owner, month: month),
                                lastPosted: latest ?? .distantPast)
            friend.uid = entry.owner
            friend.photo = profile.photo
            // the same person keeps the same id, so what is on screen doesn't restart
            if let old = self.friends.first(where: { $0.uid == entry.owner }) { friend.id = old.id }
            people.append(friend)
            theirBoards[friend.id] = days
        }
        let sorted = people.sorted { $0.lastPosted > $1.lastPosted }
        show(sorted, theirBoards)
        guestEntries = Dictionary(mine.map { ($0.guest, $0) }, uniquingKeysWith: { a, _ in a })
        hostEntries = Dictionary(theirs.map { ($0.owner, $0) }, uniquingKeysWith: { a, _ in a })
        guests = mine.compactMap { entry in
            guard let profile = profiles[entry.guest] else { return nil }
            var guest = Guest(name: profile.username, colorIndex: Friend.colorIndex(for: entry.guest))
            guest.uid = entry.guest
            guest.photo = profile.photo
            if let old = guests.first(where: { $0.uid == entry.guest }) { guest.id = old.id }
            return guest
        }.sorted { $0.name < $1.name }
        // the newest person who has you on their list and isn't on yours
        addBack = sorted.first { f in
            guard let id = f.uid else { return false }
            return guestEntries[id] == nil && !blocked.contains(id) && !skipped.contains(id)
        }
    }

    /// Puts the real friends on screen, or, in demo mode, holds them until it is switched off.
    private func show(_ people: [Friend], _ theirBoards: [Friend.ID: [BoardDay]]) {
        #if DEBUG
        if beforeDemo != nil { beforeDemo = (people, theirBoards); return }
        #endif
        friends = people
        boards = theirBoards
    }

    private var isDemo: Bool {
        #if DEBUG
        beforeDemo != nil
        #else
        false
        #endif
    }

    private func lastSeen(_ uid: String) -> Date { UserDefaults.standard.object(forKey: "friends.seen.\(uid)") as? Date ?? .distantPast }
    private var skipped: [String] { UserDefaults.standard.stringArray(forKey: "friends.skipped") ?? [] }

    /// Looks the username up and puts them on your list.
    @MainActor
    private func add(username: String) async {
        guard let server else { return }
        addError = nil
        do {
            guard let id = try await server.friends.find(username: username) else { throw FriendService.FriendError.notFound }
            try await add(uid: id)
        } catch {
            addError = (error as? FriendService.FriendError)?.errorDescription ?? "Couldn’t reach the server. Try again."
        }
    }

    @MainActor
    private func add(uid id: String) async throws {
        guard let server else { return }
        guard id != server.uid else { throw FriendService.FriendError.yourself }
        guard !blocked.contains(id) else { throw FriendService.FriendError.refused }
        if guestEntries[id] == nil { try await server.friends.add(id, to: server.uid) }
        await refresh()
    }

    func markActivityRead() { for i in activity.indices { activity[i].unread = false } }

    /// People you have blocked. They are left out everywhere until you unblock them.
    var blocked: Set<String> = []

    func block(_ person: String) {
        blocked.insert(person)
        guests.removeAll { ($0.uid ?? $0.name) == person }
        activity.removeAll { $0.who == person }
        if addBack?.key == person { addBack = nil }
        // both directions end: off your list, and you off theirs
        if let server {
            for entry in [guestEntries.removeValue(forKey: person), hostEntries.removeValue(forKey: person)].compactMap({ $0 }) {
                Task { try? await server.friends.remove(entry) }
            }
            friends.removeAll { $0.uid == person }
        }
    }

    func unblock(_ person: String) { blocked.remove(person) }

    /// What each friend has on their board (placeholder content until real boards exist).
    private(set) var boards: [Friend.ID: [BoardDay]] = [:]

    init() {
        for (i, f) in friends.enumerated() {
            var posts = [Post(kind: .photo(caption: f.latest.isEmpty ? "Rained all day" : f.latest), rotation: -2.41, image: SamplePhotos.image(i))]
            switch f.answer {
            // the prompt answer was posted first; the photo went up later in the day, so it is their latest
            case .text(let t):
                var sticky = Post(kind: .sticky(text: t), rotation: 1.8, isPromptAnswer: true)
                sticky.stickyColor = StickyColor.allCases[i % StickyColor.allCases.count]
                posts.insert(sticky, at: 0)
            case .photo(let c): posts.insert(Post(kind: .photo(caption: c), rotation: 2.4, isPromptAnswer: true, image: SamplePhotos.image(i + 2)), at: 0)
            case .existing: posts[0].isPromptAnswer = true
            }
            // oldest day first, like your own board: it ends at the newest
            boards[f.id] = [BoardDay(id: 3, posts: []), BoardDay(id: 4, posts: posts)]
        }
        // spread their last posts over the past few weeks: the ones with news posted most recently
        let now = Date()
        for i in friends.indices {
            let ago = friends[i].hasNew ? Double(i) * 3_600 + 600 : Double(i + 2) * 86_400 + 4_000
            friends[i].lastPosted = now.addingTimeInterval(-ago)
            // their newest post is the last of the day, as on your own board: the one the Friends tab shows, so it carries that same time; earlier ones a few hours before
            if var days = boards[friends[i].id], let d = days.lastIndex(where: { !$0.posts.isEmpty }) {
                let count = days[d].posts.count
                for k in 0..<count {
                    days[d].posts[k].postedAt = friends[i].lastPosted.addingTimeInterval(-Double(count - 1 - k) * 7_200)
                }
                boards[friends[i].id] = days
            }
        }
    }

    #if DEBUG
    /// What was there before demo mode, to put back.
    @ObservationIgnored private var beforeDemo: ([Friend], [Friend.ID: [BoardDay]])?

    /// Demo mode: made-up friends with boards of their own. See `DemoContent`.
    func setDemo(_ on: Bool) {
        guard on else {
            if let (people, theirBoards) = beforeDemo {
                friends = people; boards = theirBoards; beforeDemo = nil
                Task { @MainActor in await refresh() }
            }
            return
        }
        if beforeDemo == nil { beforeDemo = (friends, boards) }
        let today = Calendar.current.component(.day, from: Date())
        let now = Date()
        var made: [Friend.ID: [BoardDay]] = [:]
        friends = DemoContent.people.enumerated().map { i, person in
            let last = now.addingTimeInterval(-(person.hasNew ? Double(i) * 3_600 + 600 : Double(i - 2) * 86_400))
            var posts = person.posts
            for k in posts.indices { posts[k].postedAt = last.addingTimeInterval(-Double(posts.count - 1 - k) * 5_400) }
            let friend = Friend(name: person.name, hasNew: person.hasNew, latest: "", into: person.into,
                                answer: person.answer, lastPosted: last)
            made[friend.id] = [BoardDay(id: max(1, today - i / 3), posts: posts)]
            return friend
        }
        boards = made
    }
    #endif

    var spotsLeft: Int { Self.guestCap - guestCount }
    var isFull: Bool { guestCount >= Self.guestCap }

    /// Friends with news first (keeping their order), then everyone else.
    var ordered: [Friend] { visible.filter(\.hasNew) + visible.filter { !$0.hasNew } }
    private var visible: [Friend] { friends.filter { !blocked.contains($0.key) } }
    var withNews: [Friend] { visible.filter(\.hasNew) }

    func addBackTapped() {
        guard !isFull, addBack != nil else { return }
        if let id = addBack?.uid {
            addBack = nil
            Task { @MainActor in try? await add(uid: id) }
            return
        }
        guests.append(Guest(name: addBack?.name ?? "friend", colorIndex: guests.count))
        addBack = nil
    }

    /// Add someone by username from the Edit sheet. Does nothing when the list is full or they are already on it.
    func addGuest(name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if server != nil {
            guard !name.isEmpty else { return }
            Task { @MainActor in await add(username: name) }
            return
        }
        guard !name.isEmpty, !isFull, !blocked.contains(where: { $0.lowercased() == name.lowercased() }), !guests.contains(where: { $0.name.lowercased() == name.lowercased() }) else { return }
        guests.append(Guest(name: name, colorIndex: guests.count))
    }

    func removeGuest(_ id: Guest.ID) {
        if let server, let person = guests.first(where: { $0.id == id })?.uid, let entry = guestEntries.removeValue(forKey: person) {
            Task { try? await server.friends.remove(entry) }
        }
        guests.removeAll { $0.id == id }
    }

    /// The most recent thing on a friend's board, for their block: the last post of their newest day with posts. Boards run
    /// oldest to newest, like yours, so that is the one at the very bottom. The rest of the day is the stack behind it.
    func latestPost(of friend: Friend) -> Post? {
        boards[friend.id]?.last { !$0.posts.isEmpty }?.posts.last
    }

    /// How many posts their newest day holds: more than one shows as a stack on their block.
    func latestDayCount(of friend: Friend) -> Int {
        boards[friend.id]?.last { !$0.posts.isEmpty }?.posts.count ?? 0
    }

    /// A silent "not now": no one is told.
    func skipAddBack() {
        if let id = addBack?.uid { UserDefaults.standard.set(skipped + [id], forKey: "friends.skipped") }
        addBack = nil
    }

    func markSeen(_ id: Friend.ID) {
        guard let i = friends.firstIndex(where: { $0.id == id }) else { return }
        friends[i].hasNew = false
        if let person = friends[i].uid { UserDefaults.standard.set(Date(), forKey: "friends.seen.\(person)") }
    }
}

/// Someone on your guest list. (Stand-in for a real account until profiles exist.)
struct Guest: Identifiable, Hashable {
    var id = UUID()
    var uid: String?
    var photo: UIImage?
    var name: String
    var colorIndex: Int
    var color: Color { Friend.color(at: colorIndex) }
}

/// One line in the activity list on the Guests page.
struct Activity: Identifiable, Hashable {
    let id = UUID()
    var who: String
    var text: String
    var when: Date
    var unread: Bool
    var color: Color { Friend.color(at: Friend.names.firstIndex(of: who) ?? 0) }
}

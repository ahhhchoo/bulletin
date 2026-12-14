import SwiftUI

private let inkSoft = Color.black.opacity(0.5)
private let unseenBlue = Color(red: 0, green: 0.471, blue: 0.988)   // #0078FC

struct FriendsView: View {
    @Environment(FriendsStore.self) private var friends
    @State private var queue: QueueRequest?
    /// A friend's bulletin grows out of their card, and shrinks back toward the card of whoever you were last on.
    /// The card itself never changes, so its tilt, glow and tag are never redrawn or clipped.
    @State private var cardFrames: [Friend.ID: CGRect] = [:]
    @State private var lastShown: Friend.ID?
    @State private var showGuests = false
    @Environment(NotesStore.self) private var notes
    @Environment(AuthService.self) private var auth

    private func reload() async {
        await friends.refresh()
        await notes.load(owners: [auth.uid].compactMap { $0 } + friends.friends.compactMap(\.uid))
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The cards start gathered and are dealt out into place.
    @State private var dealt = false

    var body: some View {
        ScrollView {
            // two loose columns, the right one hanging lower, so it reads as a pile and not a table
            HStack(alignment: .top, spacing: 14) {
                column(0)
                column(1).padding(.top, 54)
            }
            .padding(.horizontal, 16)
            .padding(.top, 136)
            .padding(.bottom, 140)
            .animation(.snappy, value: friends.ordered)
        }
        .ignoresSafeArea(edges: .top)
        .scrollIndicators(.hidden)
        .background(Color("Paper"))
        .refreshable { await reload() }
        .task { await reload() }
        .onAppear { dealt = true }
        .fullScreenCover(isPresented: $showGuests) { GuestsPage() }
        .overlay { if friends.ordered.isEmpty { SharedEmptyState() } }
        .overlay(alignment: .top) {
            header { showGuests = true }
        }
        .animation(.snappy, value: friends.addBack)
        .fullScreenCover(item: $queue) { request in
            GrowingCover(origin: { cardFrames[lastShown ?? request.who[0].id] },
                         done: { withoutAnimation { queue = nil } }) { close in
                FriendQueueView(request: request, onShow: { lastShown = $0 }, close: close)
            }
            .presentationBackground(.clear)
        }
    }

    /// The cover has its own motion, so the system's slide is switched off.
    private func withoutAnimation(_ change: () -> Void) {
        var quiet = Transaction()
        quiet.disablesAnimations = true
        withTransaction(quiet, change)
    }

    private func column(_ side: Int) -> some View {
        LazyVStack(spacing: 22) {
            ForEach(Array(friends.ordered.enumerated()).filter { $0.offset % 2 == side }, id: \.element.id) { i, friend in
                card(friend, index: i, side: side)
            }
        }
    }

    private func card(_ friend: Friend, index: Int, side: Int) -> some View {
        let inward: CGFloat = side == 0 ? 1 : -1
        let tilts: [Double] = [-2.6, 2.2, 1.4, -1.8, -1.2, 2.8]
        let shown = dealt || reduceMotion
        let still = reduceMotion
        return FriendBlock(friend: friend) { open(startingAt: friend) }
            // where it sits in the layout (the tilts don't change this)
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { cardFrames[friend.id] = $0 }
            .rotationEffect(.degrees(shown ? tilts[index % tilts.count] : Double(inward) * 14))
            .offset(x: shown ? 0 : inward * 92, y: shown ? 0 : CGFloat(60 - index * 40))
            .scaleEffect(shown ? 1 : 0.7)
            .opacity(shown ? 1 : 0)
            .animation(.spring(duration: 0.75, bounce: 0.28).delay(Double(min(index, 8)) * 0.06), value: dealt)
            // the depth: cards lean back as they near the top and bottom, and turn a little toward the middle
            .visualEffect { content, proxy in
                let frame = proxy.frame(in: .scrollView(axis: .vertical))
                let height = proxy.bounds(of: .scrollView(axis: .vertical))?.height ?? 800
                let t = still ? 0 : max(-1.3, min(1.3, (frame.midY - height / 2) / (height / 2)))
                return content
                    .rotation3DEffect(.degrees(Double(-t) * 30), axis: (x: 1, y: 0, z: 0), perspective: 0.7)
                    .rotation3DEffect(.degrees(Double(inward) * (still ? 0 : 9)), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
                    .scaleEffect(1 - abs(t) * 0.1)
            }
    }

    /// "Shared" and, on the right, a person icon that jumps down to the guest list. It carries a blue dot while someone
    /// has put you on their list and you have not answered yet.
    private func header(toGuests: @escaping () -> Void) -> some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(stops: [.init(color: Color("Paper"), location: 0.78), .init(color: Color("Paper").opacity(0), location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: 112)
                .allowsHitTesting(false)
            Text("Shared").font(.system(size: 26, weight: .bold))
                .padding(.leading, 16).padding(.top, 57)
                .allowsHitTesting(false)
            Button(action: toGuests) {
                Image(systemName: "person.crop.circle")
                    .font(.system(size: 26, weight: .regular))
                    .foregroundStyle(.black)
                    .frame(width: 44, height: 44)
                    .overlay(alignment: .topTrailing) {
                        if friends.needsAttention {
                            Circle().fill(unseenBlue)
                                .overlay(Circle().strokeBorder(Color("Paper"), lineWidth: 1.5))
                                .frame(width: 12, height: 12)
                                .offset(x: -5, y: 5)
                                .transition(.scale.combined(with: .opacity))
                        }
                    }
                    .contentShape(.rect)
            }
            .buttonStyle(PressableStyle())
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.trailing, 16).padding(.top, 53)
            .accessibilityLabel(friends.needsAttention ? "Guests, something new" : "Guests")
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .ignoresSafeArea(edges: .top)
    }

    /// Tap a block: the boards with news, in order, starting on that friend. A friend with nothing new: just their board.
    private func open(startingAt first: Friend?) {
        var list = friends.withNews
        lastShown = first?.id
        if let first, !first.hasNew { withoutAnimation { queue = QueueRequest(who: [first], auto: false) }; return }
        guard !list.isEmpty else { return }
        if let first, let i = list.firstIndex(of: first) { list.move(fromOffsets: [i], toOffset: 0) }
        withoutAnimation { queue = QueueRequest(who: list, auto: true) }
    }
}

// MARK: - A friend's block

/// A friend as a big card: the last thing they posted fills it, with their name over it. Bright with a blue edge
/// until you open their bulletin; dimmed after.
private struct FriendBlock: View {
    @Environment(FriendsStore.self) private var store
    let friend: Friend
    let tap: () -> Void

    private static let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)

    var body: some View {
        Button(action: tap) {
            face
                .frame(maxWidth: .infinity)
                .frame(height: 236)
                .overlay(alignment: .bottom) { caption }
                .clipShape(Self.shape)
                .overlay(Self.shape.strokeBorder(friend.hasNew ? unseenBlue : .white, lineWidth: 3))
                .saturation(friend.hasNew ? 1 : 0.7)
                .background { stackLayers }
                .shadow(color: friend.hasNew ? unseenBlue.opacity(0.3) : .black.opacity(0.18), radius: 14, y: 8)
                .overlay(alignment: .topTrailing) {
                    if friend.hasNew {
                        Text("new")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 9).padding(.vertical, 4)
                            .background(unseenBlue, in: Capsule())
                            .offset(x: 6, y: -8)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
        }
        .buttonStyle(PressableStyle())
        .animation(.snappy, value: friend.hasNew)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(friend.hasNew ? "\(friend.name), has something new" : friend.name)
    }

    private var caption: some View {
        HStack(spacing: 8) {
            Face(color: friend.color, photo: friend.photo, size: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text(friend.name).font(Typo.pixel(14)).foregroundStyle(.white)
                Text(friend.lastPosted == .distantPast ? "nothing yet" : friend.lastPosted.formatted(.relative(presentation: .named)))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.75))
            }
            .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10).padding(.bottom, 10).padding(.top, 30)
        .background(LinearGradient(colors: [.black.opacity(0), .black.opacity(0.65)], startPoint: .top, endPoint: .bottom))
    }

    /// More than one post in their newest day: more cards fanned out behind.
    private var stackLayers: some View {
        let extra = min(2, max(0, store.latestDayCount(of: friend) - 1))
        return ZStack {
            ForEach((0..<extra).reversed(), id: \.self) { i in
                Self.shape
                    .fill(friend.color)
                    .opacity(friend.hasNew ? 1 - Double(i) * 0.35 : 0.55)
                    .rotationEffect(.degrees(i == 0 ? 5 : -5))
                    .offset(x: i == 0 ? 4 : -4, y: 4)
            }
        }
    }

    @ViewBuilder private var face: some View {
        if let post = store.latestPost(of: friend) {
            switch post.kind {
            case .sticky(let text):
                words(text, size: 19).background(post.stickyColor.body)
            case .journal(let title, let body):
                words(title.isEmpty ? body : title + "\n\n" + body, size: 13).background(Color.white)
            case .photo:
                Color("Sticky").overlay {
                    if let image = post.image { FeedPicture(image: image).scaledToFill() }
                }
            }
        } else {
            words("nothing pinned yet", size: 14).background(friend.color)
        }
    }

    private func words(_ text: String, size: CGFloat) -> some View {
        Text(text)
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(.black)
            .multilineTextAlignment(.leading)
            .padding(16)
            .padding(.bottom, 44)        // clear of the name
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - Guests

/// A person on the guest list: a soft color where their picture goes.
struct Face: View {
    var color: Color = Color(white: 0.851)          // #D9D9D9
    var photo: UIImage?
    var size: CGFloat = 32
    var body: some View {
        Circle().fill(color)
            .overlay { if let photo { Image(uiImage: photo).resizable().scaledToFill() } }
            .clipShape(Circle())
            .frame(width: size, height: size)
            .overlay(Circle().strokeBorder(Color("Paper"), lineWidth: 2))
    }
}

// MARK: - Queue

/// Grows its content out of a spot on screen and shrinks it back there. It sits in a clear cover with no system
/// animation, so the page behind stays exactly as it was.
private struct GrowingCover<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let origin: () -> CGRect?
    let done: () -> Void
    @ViewBuilder let content: (_ close: @escaping () -> Void) -> Content

    @State private var shown = false
    @State private var anchor = UnitPoint.center
    @State private var screen = CGSize(width: 402, height: 874)

    var body: some View {
        let scale: CGFloat = shown || reduceMotion ? 1 : 0.4
        let opacity: Double = shown ? 1 : 0
        let around = anchor
        content(close)
            // The status bar's room is fixed here. Left to the system it is worked out from where the page is on
            // screen, so a page that is still growing opens short at the top and then stretches.
            .padding(.top, statusBarHeight)
            .background(Color("Paper"))
            .ignoresSafeArea(edges: .top)
            .mask { RoundedRectangle(cornerRadius: shown ? 0 : 90, style: .continuous).ignoresSafeArea() }
            // a visual effect only: scaling the layout itself would drop the status bar's room while it grows,
            // and the top of the bulletin would open short and then stretch
            .visualEffect { view, _ in view.scaleEffect(scale, anchor: around).opacity(opacity) }
            .background { Color.black.opacity(shown ? 0.2 : 0).ignoresSafeArea() }
            .background { Color.clear.ignoresSafeArea().onGeometryChange(for: CGSize.self, of: \.size) { screen = $0 } }
            .onAppear {
                aim()
                withAnimation(.spring(duration: 0.42, bounce: 0.12)) { shown = true }
            }
    }

    private var statusBarHeight: CGFloat {
        (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.keyWindow?.safeAreaInsets.top ?? 59
    }

    private func aim() {
        guard let frame = origin(), screen.width > 0, screen.height > 0 else { return }
        anchor = UnitPoint(x: min(1, max(0, frame.midX / screen.width)), y: min(1, max(0, frame.midY / screen.height)))
    }

    private func close() {
        aim()
        withAnimation(.smooth(duration: 0.28), completionCriteria: .logicallyComplete) { shown = false } completion: { done() }
    }
}

/// What the full-screen cover opens on: the boards with news (one after another), or a single board.
private struct QueueRequest: Identifiable {
    let id = UUID()
    let who: [Friend]
    /// A queue plays through on its own; a single board you opened just stays.
    let auto: Bool
}

/// Only the boards with news, one at a time. Each plays for a while then moves on; touch the board to pause.
private struct FriendQueueView: View {
    @Environment(FriendsStore.self) private var store
    let request: QueueRequest
    /// Says whose board is up, so closing returns to their card.
    let onShow: (Friend.ID) -> Void
    let close: () -> Void

    private static let seconds = 12.0
    @State private var index = 0
    @State private var progress = 0.0
    @State private var busy = false
    @State private var topDim = 0.0
    @State private var finished = false
    private let tick = Timer.publish(every: 1.0 / 30, on: .main, in: .common).autoconnect()
    private var who: [Friend] { request.who }

    var body: some View {
        ZStack {
            Color("Paper").ignoresSafeArea()
            if finished { caughtUp } else { player }
        }
        .onChange(of: index, initial: true) { _, i in onShow(who[i].id) }
        .onReceive(tick) { _ in
            guard request.auto, !finished, !busy else { return }
            progress += (1.0 / 30) / Self.seconds
            if progress >= 1 { next() }
        }
    }

    private var player: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                if request.auto {
                    HStack(spacing: 5) {
                        ForEach(who.indices, id: \.self) { i in
                            Capsule().fill(.black.opacity(0.12)).frame(height: 4)
                                .overlay(alignment: .leading) {
                                    GeometryReader { g in
                                        Capsule().fill(.black)
                                            .frame(width: g.size.width * (i < index ? 1 : i == index ? progress : 0))
                                    }
                                }
                        }
                    }
                    .padding(.horizontal, 20).padding(.top, 8)
                }
            }
            .frame(maxWidth: .infinity)
            // the progress bars and status bar sit above the board, outside its scrim, so darken them to match.
            // It ends exactly where the board starts: any overlap shows as a line.
            .overlay(alignment: .bottom) { Color.black.opacity(topDim).frame(height: 160).allowsHitTesting(false) }
            .zIndex(1)
            FriendBoardView(friend: who[index],
                            nextLabel: request.auto ? (index == who.count - 1 ? "Finish" : "Next") : nil,
                            onNext: request.auto ? { next() } : nil,
                            onClose: close,
                            busy: $busy, topDim: $topDim)
                .id(who[index].id)
        }
    }

    private var caughtUp: some View {
        VStack(spacing: 0) {
            Circle().fill(.black).frame(width: 68, height: 68)
                .overlay(Image(systemName: "checkmark").font(.system(size: 28, weight: .semibold)).foregroundStyle(.white))
                .padding(.bottom, 18)
            Text("All caught up").font(.system(size: 24, weight: .semibold)).padding(.bottom, 8)
            Text("You’ve seen everything new.\nSee you next week.")
                .multilineTextAlignment(.center)
                .font(.callout).foregroundStyle(inkSoft)
            Button("Done") { close() }
                .font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                .padding(.horizontal, 26).padding(.vertical, 12)
                .background(.black, in: Capsule())
                .buttonStyle(PressableStyle())
                .padding(.top, 26)
        }
    }

    private func next() {
        store.markSeen(who[index].id)
        progress = 0
        busy = false
        if index + 1 >= who.count { finished = true } else { index += 1 }
    }
}


// MARK: - Empty state (FRN-02)

/// What the Shared tab shows before anyone has added you: a small pile of what will arrive here, and a way to invite
/// the first person.
private struct SharedEmptyState: View {
    @Environment(TipsStore.self) private var tips
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sharing = false
    @State private var sent = false
    @State private var landed = false

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 96)
            pile
                .frame(height: 300)
            Text("It’s quiet here")
                .font(.system(size: 30, weight: .heavy))
                .tracking(-0.9)
                .padding(.top, 14)
            Text("When friends add you to their guest list, you’ll be able to see their latest photos, notes, and entries here.")
                .font(.system(size: 15))
                .foregroundStyle(.black.opacity(0.55))
                .multilineTextAlignment(.center)
                .padding(.top, 10)
                .padding(.horizontal, 12)
            if sent {
                sentRow
                    .padding(.top, 20)
                    .transition(.scale(scale: 0.94).combined(with: .opacity).combined(with: .offset(y: 8)))
            }
            Spacer(minLength: 16)
            Button { sharing = true } label: {
                Text(sent ? "Invite someone else" : "Invite someone")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 54)
                    .background(.black, in: Capsule())
            }
            .buttonStyle(PressableStyle())
            Text("Once you send a link, your friend has one week to accept.")
                .font(.system(size: 13))
                .foregroundStyle(.black.opacity(0.45))
                .padding(.top, 12)
        }
        .padding(.horizontal, 27)
        .padding(.bottom, 130)
        .animation(.spring(duration: 0.5, bounce: 0.3), value: sent)
        .sheet(isPresented: $sharing) {
            ActivityView(items: ["Join me on Bulletin", tips.inviteURL]) { didSend in
                sharing = false
                if didSend { sent = true; tips.finishInvite() }
            }
            .presentationDetents([.medium, .large])
        }
        .onAppear { withAnimation(.spring(duration: 0.8, bounce: 0.3)) { landed = true } }
    }

    /// A photo, a sticky and a folded note, loosely stacked like a real bulletin.
    private var pile: some View {
        ZStack {
            // the photo already has its own red pin, so no other dot
            PostView(post: Post(kind: .photo(caption: "sandwiches at alamo square"), rotation: 0, image: SamplePhotos.onboarding), animated: false, tilt: 0)
                .rotationEffect(.degrees(-8))
                .offset(x: -62, y: -4)
                .shadow(color: .black.opacity(0.18), radius: 14, y: 10)
            PostView(post: Post(kind: .sticky(text: "tried the new place on 5th"), rotation: 0), animated: false, tilt: 0)
                .rotationEffect(.degrees(5))
                .offset(x: 70, y: -40)
                .shadow(color: .black.opacity(0.16), radius: 12, y: 8)
            PostView(post: Post(kind: .journal(title: "a slow, good day", body: "Walked the long way to work today."), rotation: 0),
                     animated: false, tilt: 0, backSheet: .intro)
                .rotationEffect(.degrees(-2))
                .offset(x: 8, y: 62)
                .shadow(color: .black.opacity(0.16), radius: 12, y: 8)
        }
        .scaleEffect(0.84)
        .scaleEffect(landed || reduceMotion ? 1 : 0.9)
        .opacity(landed || reduceMotion ? 1 : 0)
        .accessibilityHidden(true)
    }

    private var sentRow: some View {
        HStack(spacing: 12) {
            Text("1")
                .font(.system(size: 16, weight: .bold))
                .frame(width: 38, height: 38)
                .background(Color("Sticky"), in: Circle())
            VStack(alignment: .leading, spacing: 1) {
                Text("Invite sent").font(.system(size: 15, weight: .semibold))
                Text("Waiting on them · 7 days left").font(.system(size: 13)).foregroundStyle(.black.opacity(0.5))
            }
            Spacer()
        }
        .padding(12)
        .background(.white, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.black.opacity(0.12), lineWidth: 1))
    }
}

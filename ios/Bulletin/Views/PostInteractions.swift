import SwiftUI

// MARK: - A pinned post you can touch

/// Dragging only carries the post's id around; reordering is done by the store.
struct PostToken: Codable, Transferable {
    let id: UUID
    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .json)
    }
}

/// One post on the board.
/// - Tap: opens it (sticky and photo as a card in place, folded notes as a full page).
/// - Long-press: lifts it with a haptic and offers Edit and Delete. Keep going and drag it to
///   reorder within its day, like moving apps on the home screen.
struct PostCell: View {
    @Environment(BoardStore.self) private var store
    @Environment(NotesStore.self) private var notes
    let post: Post

    @State private var frame: CGRect = .zero
    @State private var glow = 0.0
    @State private var taps = 0                 // a light tap of feedback when it opens               // the soft pulse after tapping the answered prompt card

    var body: some View {
        PostView(post: post)
            .overlay(alignment: .topTrailing) {
                // friends' notes live under the photo; the board only shows that there are some
                if case .photo = post.kind, notes.count(post.id) > 0 { NoteBadge(count: notes.count(post.id)).offset(x: 8, y: -9) }
            }
            .opacity(store.openedPostID == post.id ? 0 : 1)       // the opened card stands in for it
            .shadow(color: Color("DayPink").opacity(0.75 * glow), radius: 22)
            .scaleEffect(1 + 0.04 * glow)
            .onChange(of: store.highlightedPostID) { _, id in
                guard id == post.id else { return }
                store.highlightedPostID = nil
                withAnimation(.easeOut(duration: 0.3)) { glow = 1 }
                Task {
                    try? await Task.sleep(for: .milliseconds(300))
                    withAnimation(.easeOut(duration: 1.7)) { glow = 0 }       // soft, then it fades
                }
            }
            .contentShape(.rect)
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { frame = $0 }
            .onTapGesture(perform: open)
            .sensoryFeedback(.impact(weight: .light), trigger: taps)
            .contextMenu { menu }
            // Drag to reorder: as the dragged post passes over another, the two swap places right away, so you can see
            // the day rearranging (like apps on the home screen). A "move" drop shows no "+" badge.
            .onDrag {
                store.draggingID = post.id
                return NSItemProvider(object: post.id.uuidString as NSString)
            } preview: {
                PostView(post: post, animated: false).scaleEffect(1.06)
            }
            .onDrop(of: [.plainText], delegate: ReorderDrop(target: post.id, store: store))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(named: "Edit") { edit() }
            .accessibilityAction(named: "Delete") { store.deleteRequest = post.id }
    }

    @ViewBuilder private var menu: some View {
        Button(editTitle, systemImage: "pencil", action: edit)
        Button("Delete", systemImage: "trash", role: .destructive) { store.deleteRequest = post.id }
    }

    private var editTitle: String {
        if case .photo = post.kind { return "Edit caption" }
        return "Edit"
    }

    private func edit() {
        store.editRequest = post.id
    }

    private func open() {
        taps += 1
        if case .journal = post.kind {
            store.openedJournalID = post.id
        } else {
            store.openedFrame = frame
            store.openedPostID = post.id
        }
    }
}

/// Moves the dragged post into the place of the one it is over, as it passes over it.
private struct ReorderDrop: DropDelegate {
    let target: Post.ID
    let store: BoardStore

    func dropEntered(info: DropInfo) {
        guard let dragged = store.draggingID, dragged != target else { return }
        withAnimation(.spring(duration: 0.35, bounce: 0.2)) { _ = store.reorder(dragged, onto: target) }
    }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool {
        store.draggingID = nil
        return true
    }
}

// MARK: - Opened card, in place

/// A sticky or photo opened where it sits on your own board.
struct OpenedPostOverlay: View {
    @Environment(BoardStore.self) private var store
    let post: Post

    var body: some View {
        PostDetailView(post: post,
                       origin: store.openedFrame,
                       dayLabel: store.dayID(of: post.id).map(store.fullLabel),
                       owner: true,
                       friendName: "") { store.openedPostID = nil }
    }
}

/// The detailed view: the post straightens up and grows, and the board dims behind it. Tap outside or pull it down
/// to put it back.
///
/// A photo can have notes from friends under it; photos open in `PhotoDetailView`, where the notes pile up as you scroll.
struct PostDetailView: View {
    let post: Post
    /// Where it was on screen, so it grows from there. Nil: it grows from the middle (a friend's photo).
    let origin: CGRect?
    let dayLabel: String?
    /// Your own post (read, reply, tuck away) or a friend's (leave a note).
    let owner: Bool
    let friendName: String
    let onClose: () -> Void

    @State private var expanded = false
    @State private var notesOpen = false
    @State private var cardSize = CGSize(width: 156, height: 150)
    @State private var pull: CGFloat = 0

    private var isPhoto: Bool { if case .photo = post.kind { true } else { false } }

    var body: some View {
        // photos open the new way: a flat dark backdrop, a big portrait photo and friends' notes piling up under it
        if case .journal = post.kind {
            // an essay is for reading: the same full page as on your own board
            JournalPage(post: post, onClose: onClose)
        } else if isPhoto {
            PhotoDetailView(post: post, origin: origin, dayLabel: dayLabel, owner: owner, friendName: friendName, onClose: onClose)
        } else {
            stickyBody
        }
    }

    private var stickyBody: some View {
        GeometryReader { geo in
            let start = origin.map { CGPoint(x: $0.midX, y: $0.midY) } ?? CGPoint(x: geo.size.width / 2, y: geo.size.height * 0.4)
            let target = CGPoint(x: geo.size.width / 2, y: geo.size.height * 0.40 + pull)
            // Photos open bigger than notes: they are the thing you want a good look at.
            // Wide photos are short, so they can open nearly edge to edge without crowding the screen.
            let isLandscape = (post.image?.aspect ?? 1) > 1.1
            let scale = min(isPhoto ? (isLandscape ? 2.4 : 1.9) : 1.55,
                            (geo.size.width - (isLandscape ? 36 : 48)) / max(cardSize.width, 1),
                            geo.size.height * 0.6 / max(cardSize.height, 1))
            // With the notes layer open the photo shrinks back to about its pinned size, up at the top.
            let small = min(scale, 1.0)
            let smallTarget = CGPoint(x: geo.size.width / 2, y: 64 + cardSize.height * small / 2)
            let shownScale = notesOpen ? small : scale
            let shownTarget = notesOpen ? smallTarget : target
            // The caption is 14pt on screen whatever the zoom, so a long one runs below the card; keep the date clear of it.
            let captionHang: CGFloat = {
                guard case .photo(let c) = post.kind, !c.isEmpty else { return 0 }
                let size = 14 / shownScale
                let perLine = max(1, Int((PhotoMetrics.pinWidth - 26) / (size * 0.6)))
                let lines = (c.count + perLine - 1) / perLine
                return max(0, CGFloat(lines) * size * 1.3 + 20 - 43)
            }()

            ZStack {
                ZStack {
                    Rectangle().fill(.ultraThinMaterial).opacity(expanded ? 0.4 : 0)   // just a hint of blur
                    Color.black.opacity(expanded ? 0.5 : 0)
                }
                    .ignoresSafeArea()
                    .onTapGesture { if notesOpen { notesOpen = false } else { close() } }

                PostView(post: post, animated: false, tilt: expanded ? 0 : 1, fullCaption: true,
                         captionSize: 14 / shownScale, captionVisible: expanded)
                    .fixedSize()
                    .onGeometryChange(for: CGSize.self, of: \.size) { cardSize = $0 }
                    .scaleEffect(expanded ? shownScale : 1)
                    .shadow(color: .black.opacity(expanded ? 0.22 : 0), radius: 18, y: 10)
                    .position(expanded ? shownTarget : start)
                    .gesture(
                        DragGesture()
                            .onChanged { if !notesOpen { pull = max(0, $0.translation.height) } }
                            .onEnded { value in
                                if notesOpen { return }
                                if value.translation.height > 90 { close() }
                                else { withAnimation(.spring(duration: 0.35, bounce: 0.3)) { pull = 0 } }
                            }
                    )

                details
                    .position(x: geo.size.width / 2,
                              y: target.y + cardSize.height * scale / 2 + 34 + captionHang * scale)
                    .opacity(expanded && !notesOpen ? 1 : 0)
                    .animation(.easeOut(duration: 0.25).delay(expanded ? 0.2 : 0), value: expanded)
                    .animation(.easeOut(duration: 0.15), value: notesOpen)

            }
            .animation(.spring(duration: 0.45, bounce: 0.12), value: notesOpen)
        }
        .ignoresSafeArea()
        .onAppear { withAnimation(.spring(duration: 0.5, bounce: 0.2)) { expanded = true } }
    }

    /// When it was posted, in the same words and style as an opened photo ("Nov 13, 2026 at 11:58 PM"), and when it
    /// was added if it was clipped on to an earlier day.
    private var details: some View {
        VStack(spacing: 2) {
            Text(post.postedAt.postStamp)
            if post.isClipped, let added = post.addedLabel { Text("Added \(added)") }
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(.white.opacity(0.8))
    }

    private func close() {
        withAnimation(.spring(duration: 0.42, bounce: 0.12)) { expanded = false; pull = 0 }
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            onClose()
        }
    }
}

// MARK: - Folded note, opened

/// Folded notes open into a full page for reading, set in the same type as the card on the board.
struct JournalPage: View {
    let post: Post
    let onClose: () -> Void
    @State private var viewport: CGFloat = 0

    private var title: String { if case .journal(let t, _) = post.kind { t } else { "" } }
    private var text: String { if case .journal(_, let b) = post.kind { b } else { "" } }
    private var readMinutes: Int { max(1, text.split(separator: " ").count / 200) }

    var body: some View {
        ZStack(alignment: .top) {
            // the board behind it, darkened with a hint of blur: the same backdrop as an opened sticky
            ZStack {
                Rectangle().fill(.ultraThinMaterial).opacity(0.4)
                Color.black.opacity(0.5)
            }
            .ignoresSafeArea()
            .contentShape(.rect)
            .onTapGesture(perform: close)

            VStack(alignment: .leading, spacing: 0) {
                Button(action: close) {
                    Text("Close")
                        .font(.system(size: 17))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 20).padding(.vertical, 12)
                        .background(.white.opacity(0.9), in: Capsule())
                        .shadow(color: .black.opacity(0.08), radius: 8, y: 2)
                }
                .buttonStyle(PressableStyle())
                .padding(.horizontal, 20).padding(.top, 6)
                .padding(.bottom, 8)

                ScrollView {
                    // the whole scrolling area is the backdrop: a tap anywhere off the page closes it
                    page
                        .contentShape(.rect)
                        .onTapGesture {}      // a tap on the page itself does nothing
                        .padding(.horizontal, 20)
                        .padding(.top, 14)
                        .padding(.bottom, 40)
                        .frame(maxWidth: .infinity, minHeight: viewport, alignment: .top)
                        .contentShape(.rect)
                        .onTapGesture(perform: close)
                }
                .scrollIndicators(.hidden)
                // the page slides softly under the Close button instead of stopping at a hard edge
                .mask {
                    VStack(spacing: 0) {
                        LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 22)
                        Rectangle()
                    }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { viewport = $0 }
            }
        }
        .transition(.opacity)
    }

    private var page: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(post.postedAt.postStamp)
                if post.isClipped, let added = post.addedLabel { Text("Added \(added)") }
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.black.opacity(0.45))
            if !title.isEmpty {
                Text(title)
                    .font(.system(size: 24, weight: .semibold))
            }
            Text(text)
                .font(Typo.scaled(16, .medium, relativeTo: .body))
                .foregroundStyle(.black.opacity(0.75))
                .lineSpacing(5)
            Text("\(readMinutes) min read")
                .font(Typo.scaled(12, .regular, relativeTo: .caption))
                .foregroundStyle(.black.opacity(0.6))
        }
        .foregroundStyle(.black)
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CutCornerShape().fill(.white))
        .overlay(alignment: .bottomTrailing) {
            PaperFold().fill(.black.opacity(0.05)).frame(width: 26.6, height: 26.6)
        }
        .shadow(color: .black.opacity(0.1), radius: 2, y: 1)
    }

    private func close() { withAnimation(.snappy(duration: 0.3)) { onClose() } }
}

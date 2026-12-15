import SwiftUI

/// One month on the wall: the question that was asked and what you said.
struct PromptMemory: Identifiable {
    let id: String              // "2026-12"
    let question: String
    let answer: Post?           // nil: this month, not answered yet

    var date: Date { BoardCalendar.date(forKey: id) }
}

/// Every monthly prompt and your answer to it, splayed out on a curved wall you can look around.
///
/// This month sits in the middle and older months spiral out from it. Drag to move, pinch to come closer or step
/// back, tap a card to fly up to it. The depth is worked out here (a little perspective over a gentle cylinder), so
/// the cards stay ordinary SwiftUI views.
struct PromptWallView: View {
    @Environment(BoardStore.self) private var board
    @Environment(ShelfStore.self) private var shelf
    @Environment(PostService.self) private var postService
    @Environment(AuthService.self) private var auth
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss

    /// Answer this month's prompt (closes the wall first).
    let onAnswer: () -> Void

    @State private var past: [PromptMemory] = []
    @State private var splayed = false
    @State private var camera = CGPoint.zero        // the point of the wall in the middle of the screen
    @State private var dragStart: CGPoint?
    @State private var lean = CGSize.zero           // the wall tips a little the way you are moving it
    @State private var zoom = PromptWallView.restingZoom
    @State private var pinchStart: CGFloat?
    @State private var focused: PromptMemory.ID?

    private static let card = CGSize(width: 176, height: 262)
    private static let cell = CGSize(width: 204, height: 296)
    private static let radius: CGFloat = 640        // how tightly the wall curves
    private static let eye: CGFloat = 900           // how far you stand from it
    private static let restingZoom: CGFloat = 0.82  // far enough back to see the neighbors

    // MARK: what is on the wall

    private var memories: [PromptMemory] {
        let now = board.monthKey
        let current = PromptMemory(id: now, question: board.prompt, answer: board.promptAnswerID.flatMap { board.post($0) })
        var older = past.filter { $0.id != now }
        #if DEBUG
        if shelf.showsDemoMonths {
            let demo = DemoContent.memories.filter { d in d.id != now && !older.contains { $0.id == d.id } }
            older += demo
        }
        #endif
        return [current] + older.sorted { $0.id > $1.id }
    }

    private func load() async {
        guard let uid = auth.uid else { return }
        guard let found = try? await postService.loadPromptAnswers(uid: uid) else { return }
        var list: [PromptMemory] = []
        for (month, post) in found {
            let date = BoardCalendar.date(forKey: month)
            let question = await PromptCalendar.remoteText(for: date) ?? PromptCalendar.text(for: date)
            list.append(PromptMemory(id: month, question: question, answer: post))
        }
        withAnimation(.spring(duration: 0.8, bounce: 0.2)) { past = list }
    }

    /// Cell 0 is the middle; the rest wind around it.
    private static func spot(_ index: Int) -> CGPoint {
        var x = 0, y = 0, dx = 1, dy = 0, run = 1, stepped = 0, turns = 0
        for _ in 0..<index {
            x += dx; y += dy; stepped += 1
            if stepped == run {
                stepped = 0
                (dx, dy) = (-dy, dx)
                turns += 1
                if turns.isMultiple(of: 2) { run += 1 }
            }
        }
        return CGPoint(x: CGFloat(x) * cell.width, y: CGFloat(y) * cell.height)
    }

    /// A small, steady offset per card, so the wall has layers and nothing sits too squarely.
    private static func scatter(_ index: Int) -> (depth: CGFloat, tilt: Double) {
        guard index > 0 else { return (30, 0) }
        let depths: [CGFloat] = [-40, 25, -90, 0, -60, 45, -20]
        let tilts: [Double] = [-2.2, 1.6, -1.1, 2.4, -1.8]
        return (depths[index % depths.count], tilts[index % tilts.count])
    }

    // MARK: view

    var body: some View {
        let items = memories
        GeometryReader { geo in
            ZStack {
                RadialGradient(colors: [Color(white: 0.16), .black], center: .center, startRadius: 20, endRadius: geo.size.height * 0.7)
                    .contentShape(.rect)
                    .onTapGesture { stepBack() }
                    .zIndex(-100_000)          // cards set back have negative depth: they still sit in front of this

                ForEach(Array(items.enumerated()), id: \.element.id) { i, memory in
                    placed(memory, index: i, in: geo.size)
                }
            }
            .rotation3DEffect(.degrees(Double(lean.width)), axis: (x: 0, y: 1, z: 0), perspective: 0.4)
            .rotation3DEffect(.degrees(Double(-lean.height)), axis: (x: 1, y: 0, z: 0), perspective: 0.4)
            .contentShape(.rect)
            .gesture(drag(items.count))
            .simultaneousGesture(pinch)
        }
        .ignoresSafeArea()
        .overlay { scrims }
        .overlay(alignment: .top) { header }
        .overlay(alignment: .bottom) { footer(items) }
        .preferredColorScheme(.dark)          // light status bar over the dark
        .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.6), trigger: focused)
        .task { await load() }
        .onAppear { splayed = true }
    }

    /// Keeps the title and the hint readable over whatever card is under them.
    private var scrims: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.black, .black.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: 170)
            Spacer()
            LinearGradient(colors: [.black.opacity(0), .black], startPoint: .top, endPoint: .bottom).frame(height: 130)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    private var header: some View {
        HStack {
            Text("Your answers")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.white)
            Spacer()
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(.white.opacity(0.14), in: Circle())
                    .contentShape(.circle)
            }
            .buttonStyle(PressableStyle())
            .accessibilityLabel("Close")
        }
        .padding(.horizontal, 20).padding(.top, 8)
    }

    @ViewBuilder private func footer(_ items: [PromptMemory]) -> some View {
        Group {
            if focused == board.monthKey, items.first?.answer == nil {
                Button { dismiss(); onAnswer() } label: {
                    Text("Answer this one")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 22).frame(height: 46)
                        .background(.white, in: Capsule())
                }
                .buttonStyle(PressableStyle())
            } else {
                Text(focused == nil ? "drag to look around · pinch to zoom · tap a card" : "tap anywhere to step back")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.55))
                    .allowsHitTesting(false)
            }
        }
        .padding(.bottom, 18)
    }

    // MARK: the 3D

    private func placed(_ memory: PromptMemory, index: Int, in size: CGSize) -> some View {
        let home = Self.spot(index)
        let extra = Self.scatter(index)
        let isFocus = focused == memory.id
        let dx = splayed ? home.x - camera.x : 0
        let dy = splayed ? home.y - camera.y : CGFloat(index) * 2
        let angle = reduceMotion ? 0 : min(1.25, max(-1.25, dx / Self.radius))
        let x = reduceMotion ? dx : Self.radius * sin(angle)
        let z: CGFloat = isFocus ? 0 : (splayed ? extra.depth : CGFloat(-index) * 8) - Self.radius * (1 - cos(angle))
        let near = Self.eye / (Self.eye - z)
        let scale = near * zoom * (splayed ? 1 : 0.7)
        // cards further back fade into the dark; while one is picked, the others step aside
        let fog = max(0.25, min(1, 1 + z / 520))
        let dim = focused == nil || isFocus ? fog : fog * 0.3

        return MemoryCard(memory: memory)
            .frame(width: Self.card.width, height: Self.card.height)
            .brightness(Double(dim) - 1)
            .rotation3DEffect(.radians(isFocus ? 0 : Double(angle) * 0.8), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
            .rotationEffect(.degrees(isFocus ? 0 : splayed ? extra.tilt : extra.tilt * 4))
            .scaleEffect(scale)
            .position(x: size.width / 2 + x * near * zoom, y: size.height / 2 + dy * near * zoom)
            .zIndex(isFocus ? 1000 : Double(z) - Double(index) * 0.01)
            .animation(reduceMotion ? nil : .spring(duration: 0.85, bounce: 0.22).delay(Double(min(index, 14)) * 0.045), value: splayed)
            .onTapGesture { fly(to: memory.id, at: home, in: size) }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
    }

    private func fly(to id: PromptMemory.ID, at home: CGPoint, in size: CGSize) {
        guard focused != id else { return stepBack() }
        withAnimation(.spring(duration: 0.65, bounce: 0.18)) {
            focused = id
            camera = home
            zoom = min(2, size.width * 0.82 / Self.card.width)
        }
    }

    private func stepBack() {
        guard focused != nil else { return }
        withAnimation(.spring(duration: 0.6, bounce: 0.15)) {
            focused = nil
            zoom = Self.restingZoom
        }
    }

    /// Keeps the middle of the screen over the wall, so it can't be flung away.
    private func clamped(_ p: CGPoint, count: Int) -> CGPoint {
        let spots = (0..<max(1, count)).map(Self.spot)
        let xs = spots.map(\.x), ys = spots.map(\.y)
        return CGPoint(x: min(xs.max()!, max(xs.min()!, p.x)), y: min(ys.max()!, max(ys.min()!, p.y)))
    }

    private func drag(_ count: Int) -> some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { v in
                if dragStart == nil {
                    dragStart = camera
                    if focused != nil { stepBack() }
                }
                guard let start = dragStart else { return }
                camera = CGPoint(x: start.x - v.translation.width / zoom, y: start.y - v.translation.height / zoom)
                if !reduceMotion {
                    lean = CGSize(width: max(-9, min(9, v.velocity.width / 140)), height: max(-7, min(7, v.velocity.height / 180)))
                }
            }
            .onEnded { v in
                guard let start = dragStart else { return }
                dragStart = nil
                let end = CGPoint(x: start.x - v.predictedEndTranslation.width / zoom, y: start.y - v.predictedEndTranslation.height / zoom)
                withAnimation(.spring(duration: 0.8, bounce: 0.18)) {
                    camera = clamped(end, count: count)
                    lean = .zero
                }
            }
    }

    private var pinch: some Gesture {
        MagnifyGesture()
            .onChanged { v in
                if pinchStart == nil { pinchStart = zoom }
                zoom = min(2.2, max(0.45, (pinchStart ?? 1) * v.magnification))
            }
            .onEnded { _ in pinchStart = nil }
    }
}

/// A month as a card: the question on a white slip, the answer under it as it was pinned.
private struct MemoryCard: View {
    let memory: PromptMemory

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(BoardCalendar.format("MMMM yyyy", memory.date))
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.black.opacity(0.45))
                Text(memory.question)
                    .font(Typo.pixel(11))
                    .foregroundStyle(.black)
                    .lineLimit(3)
                    .minimumScaleFactor(0.85)
                    .multilineTextAlignment(.leading)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            answer
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder private var answer: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        if let post = memory.answer {
            switch post.kind {
            case .photo(let caption):
                VStack(spacing: 0) {
                    Color("Sticky")
                        .overlay {
                            if let image = post.image?.uiImage {
                                Image(uiImage: image).resizable().scaledToFill()
                            }
                        }
                        .clipShape(shape)
                        .overlay(shape.strokeBorder(.white, lineWidth: 3))
                    if !caption.isEmpty {
                        Text(caption)
                            .font(Typo.pixel(10))
                            .foregroundStyle(.black)
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                            .padding(7)
                            .frame(maxWidth: .infinity)
                            .background(.white)
                            .padding(.horizontal, 8)
                    }
                }
            case .sticky(let text):
                paper(post.stickyColor.body) {
                    Text(text).font(.system(size: 15, weight: .medium))
                }
            case .journal(let title, let body):
                paper(Color("Paper")) {
                    VStack(alignment: .leading, spacing: 6) {
                        if !title.isEmpty { Text(title).font(.system(size: 14, weight: .semibold)) }
                        Text(body).font(.system(size: 11))
                    }
                }
            }
        } else {
            Text("waiting for your answer…")
                .font(Typo.pixel(11))
                .foregroundStyle(.white.opacity(0.7))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(shape.strokeBorder(.white.opacity(0.45), style: StrokeStyle(lineWidth: 1.2, dash: [5, 4])))
        }
    }

    private func paper(_ color: Color, @ViewBuilder _ text: () -> some View) -> some View {
        text()
            .foregroundStyle(.black)
            .multilineTextAlignment(.leading)
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(color, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .clipped()
    }
}

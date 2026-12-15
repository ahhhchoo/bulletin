import SwiftUI

/// BRD-01 "currently into", being edited. The masthead stays where it is, the card turns into a text field
/// (caret and all), and what you were into in earlier months sits under "Looking back".
/// Return, or a tap anywhere outside the field, saves it.
struct IntoEditor: View {
    @Environment(BoardStore.self) private var store
    let close: () -> Void

    @State private var draft = ""
    @FocusState private var focused: Bool

    private var trimmed: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color("Paper")
                .ignoresSafeArea()
                .contentShape(.rect)
                .onTapGesture(perform: commit)

            Text("My \(store.monthName)")
                .font(Typo.scaled(24, .medium, relativeTo: .title))
                .padding(.leading, 28)
                .offset(y: 15)
                .allowsHitTesting(false)

            // Cancel throws the edit away; Done keeps it
            HStack(spacing: 8) {
                Button("Cancel", action: close)
                    .foregroundStyle(.black.opacity(0.6))
                    .modifier(PillButton())
                Button("Done", action: commit)
                    .fontWeight(.semibold)
                    .disabled(trimmed.isEmpty)
                    .modifier(PillButton())
            }
            .font(.system(size: 15))
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.trailing, 20)
            .offset(y: 10)

            // one card: the field. (It used to sit in a row with the prompt card and page dots, which looked swipeable.)
            intoCard
                .padding(.horizontal, 20)
                .offset(y: 66)

            Text("Looking back")
                .font(Typo.scaled(14, .medium, relativeTo: .subheadline))
                .foregroundStyle(.black.opacity(0.5))
                .padding(.leading, 35)
                .offset(y: 172)
                .allowsHitTesting(false)

            ScrollView {
                VStack(spacing: 6) {
                    let now = trimmed.isEmpty ? store.currentlyInto : draft
                    if !now.isEmpty { row("\(store.monthName):", now) }
                    ForEach(store.intoEarlierThisMonth, id: \.self) { row("earlier this month:", $0) }
                    ForEach(store.intoHistory) { row("\($0.month):", $0.text) }
                    if store.intoEarlierThisMonth.isEmpty && store.intoHistory.isEmpty { firstTime }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
            }
            .scrollIndicators(.hidden)
            .simultaneousGesture(TapGesture().onEnded(commit))    // empty space under the rows counts as "outside"
            .padding(.top, 198)
        }
        .foregroundStyle(.black)
        .onAppear { draft = store.currentlyInto; focused = true }
    }

    /// The field, in the board's chat style: the "Currently into:" label above what you type.
    private var intoCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Currently into:")
                .font(Typo.pixel(12))
                .foregroundStyle(.black.opacity(0.55))
            TextField("what are you into?", text: $draft)
                .font(Typo.scaled(20, .medium, relativeTo: .title3))
                .foregroundStyle(.black)
                .focused($focused)
                .submitLabel(.done)
                .onSubmit(commit)
                .tint(.black)
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, minHeight: 84, alignment: .leading)
        .background(.white, in: RoundedRectangle(cornerRadius: 23, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 23, style: .continuous).strokeBorder(.black.opacity(0.08), lineWidth: 1))
    }

    /// Nothing to look back on yet: say what will appear here, with a blank row in its place.
    private var firstTime: some View {
        VStack(alignment: .leading, spacing: 10) {
            RoundedRectangle(cornerRadius: 23, style: .continuous)
                .strokeBorder(.black.opacity(0.15), style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
                .frame(height: 55)
                .overlay(alignment: .leading) {
                    Text("next month, this month’s lands here")
                        .font(Typo.pixel(12))
                        .foregroundStyle(.black.opacity(0.35))
                        .padding(.leading, 20)
                }
            Text("Each month keeps what you were into, so you can look back on it later.")
                .font(.system(size: 13))
                .foregroundStyle(.black.opacity(0.45))
                .padding(.horizontal, 8)
        }
        .padding(.top, 4)
    }

    private func row(_ label: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).foregroundStyle(.black.opacity(0.5))
            Text(text).foregroundStyle(.black)
        }
        .font(Typo.scaled(14, .medium, relativeTo: .subheadline))
        .padding(.leading, 20)
        .frame(maxWidth: .infinity, minHeight: 55, alignment: .leading)
        .overlay(RoundedRectangle(cornerRadius: 23, style: .continuous).strokeBorder(Color(red: 0.141, green: 0.325, blue: 0.6).opacity(0.1), lineWidth: 1))
    }

    private func commit() {
        store.setInto(draft)       // empty or unchanged keeps what was there
        close()
    }
}

private struct PillButton: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 16)
            .frame(height: 36)
            .background(.white.opacity(0.9), in: Capsule())
            .shadow(color: .black.opacity(0.06), radius: 6, y: 2)
            .buttonStyle(PressableStyle())
    }
}

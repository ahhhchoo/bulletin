import SwiftUI

/// The Privacy Policy and the Terms. The words live in `Legal/*.md`, so there is one copy to edit and to put online.
enum LegalDocument: String, Identifiable {
    case privacy = "PrivacyPolicy", terms = "Terms"
    var id: String { rawValue }

    var lines: [String] {
        guard let url = Bundle.main.url(forResource: rawValue, withExtension: "md"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").map(String.init)
    }
}

struct LegalView: View {
    let document: LegalDocument
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color("Paper").ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(document.lines.enumerated()), id: \.offset) { _, line in
                        if line.hasPrefix("# ") {
                            Text(line.dropFirst(2)).font(.system(size: 28, weight: .heavy)).padding(.trailing, 40)
                        } else if line.hasPrefix("## ") {
                            Text(line.dropFirst(3)).font(.system(size: 18, weight: .bold)).padding(.top, 14)
                        } else if line.hasPrefix("- ") {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text("•")
                                Text(line.dropFirst(2))
                            }
                            .font(.system(size: 15))
                        } else {
                            Text(line).font(.system(size: 15))
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24).padding(.top, 28).padding(.bottom, 50)
            }
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).foregroundStyle(.black)
                    .frame(width: 36, height: 36).background(.white, in: Circle())
                    .overlay(Circle().strokeBorder(.black.opacity(0.12), lineWidth: 1))
            }
            .buttonStyle(PressableStyle())
            .accessibilityLabel("Close")
            .padding(.trailing, 18).padding(.top, 18)
        }
    }
}

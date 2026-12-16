import SwiftUI

/// One card on the workspace: an excerpt (quote + source) or a free note.
struct CardView: View {
    let card: Card
    let sourceLabel: String?
    let isLinkSource: Bool
    let isPulsing: Bool
    var isEditable = true
    /// Plain text instead of a text field, for rendering into exports.
    var isStatic = false
    let onCommitText: (String) -> Void

    @State private var draft: String = ""
    @FocusState private var editing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if card.isExcerpt {
                excerptBody
            } else {
                noteBody
            }
        }
        .padding(12)
        .frame(width: card.width, alignment: .leading)
        .background(background, in: RoundedRectangle(cornerRadius: 10))
        .background(Color(uiColor: .systemBackground), in: RoundedRectangle(cornerRadius: 10))
        .overlay(alignment: .leading) {
            if card.isExcerpt {
                UnevenRoundedRectangle(topLeadingRadius: 10, bottomLeadingRadius: 10)
                    .fill(card.color.color)
                    .frame(width: 5)
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(isLinkSource ? Color.accentColor : Color.black.opacity(0.08),
                              lineWidth: isLinkSource ? 3 : 1)
        )
        .shadow(color: .black.opacity(isPulsing ? 0.28 : 0.12), radius: isPulsing ? 14 : 5, y: 2)
        .scaleEffect(isPulsing ? 1.04 : 1)
        .animation(.spring(duration: 0.35), value: isPulsing)
        .onAppear { draft = card.text }
        .onChange(of: card.text) { _, new in if !editing { draft = new } }
    }

    private var background: Color {
        card.isExcerpt ? Color(uiColor: .systemBackground) : card.color.color.opacity(0.35)
    }

    private var excerptBody: some View {
        Group {
            Text("“\(card.text)”")
                .font(.system(.callout, design: .serif))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .lineLimit(14)
            if let sourceLabel {
                Label(sourceLabel, systemImage: "arrow.uturn.backward")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.leading, 6)
    }

    private var noteBody: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                Image(systemName: "line.3.horizontal")
                Text("Note")
            }
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
            if isStatic {
                Text(card.text)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                TextField("Type a note…", text: $draft, axis: .vertical)
                    .font(.callout)
                    .lineLimit(1...20)
                    .focused($editing)
                    .disabled(!isEditable)
                    .onChange(of: draft) { _, new in onCommitText(new) }
            }
        }
    }
}

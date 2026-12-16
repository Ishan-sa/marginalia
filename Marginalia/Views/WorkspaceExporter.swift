import SwiftUI
import PencilKit

/// Renders the workspace (cards, connections and ink) to a one-page vector
/// PDF cropped to the content, in light mode so it prints well.
@MainActor
enum WorkspaceExporter {
    static func pdf(for session: ProjectSession) -> Data? {
        let drawing = (try? PKDrawing(data: session.project.workspace.drawing)) ?? PKDrawing()
        guard let content = contentBounds(cards: session.cards, drawing: drawing) else { return nil }
        let rect = content.insetBy(dx: -48, dy: -48)

        let ink: UIImage? = drawing.strokes.isEmpty ? nil : {
            var image: UIImage?
            // PencilKit renders adaptive colours using the current trait
            // collection; render in light mode to match the page.
            UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
                image = drawing.image(from: rect, scale: 2)
            }
            return image
        }()

        let snapshot = WorkspaceSnapshot(session: session, origin: rect.origin, ink: ink)
            .frame(width: rect.width, height: rect.height, alignment: .topLeading)
            .environment(\.colorScheme, .light)

        let renderer = ImageRenderer(content: snapshot)
        let data = NSMutableData()
        renderer.render { size, draw in
            var box = CGRect(origin: .zero, size: size)
            guard let consumer = CGDataConsumer(data: data as CFMutableData),
                  let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return }
            context.beginPDFPage(nil)
            draw(context)
            context.endPDFPage()
            context.closePDF()
        }
        return data.length > 0 ? data as Data : nil
    }

    /// Rough area the cards and ink cover. Card heights aren't stored, so
    /// they are estimated from the text length.
    static func contentBounds(cards: [Card], drawing: PKDrawing) -> CGRect? {
        var rect: CGRect?
        for card in cards {
            let charsPerLine = max(1, (card.width - 40) / 7.5)
            let lines = ceil(Double(card.text.count) / charsPerLine) + (card.isExcerpt ? 1 : 1)
            let height = min(lines, 16) * 20 + 40
            let frame = CGRect(x: card.x - card.width / 2, y: card.y - height / 2,
                               width: card.width, height: height)
            rect = rect.map { $0.union(frame) } ?? frame
        }
        if !drawing.strokes.isEmpty {
            rect = rect.map { $0.union(drawing.bounds) } ?? drawing.bounds
        }
        return rect
    }
}

private struct WorkspaceSnapshot: View {
    let session: ProjectSession
    let origin: CGPoint
    let ink: UIImage?

    var body: some View {
        let shift = { (p: CGPoint) in CGPoint(x: p.x - origin.x, y: p.y - origin.y) }
        let positions = Dictionary(uniqueKeysWithValues: session.cards.map { ($0.id, shift($0.position)) })
        ZStack(alignment: .topLeading) {
            Color.white
            LinksLayer(links: session.links, positions: positions)
            ForEach(session.cards) { card in
                CardView(card: card,
                         sourceLabel: card.anchor.map(session.sourceLabel(for:)),
                         isLinkSource: false,
                         isPulsing: false,
                         isEditable: false,
                         isStatic: true,
                         onCommitText: { _ in })
                    .position(positions[card.id] ?? .zero)
            }
            if let ink {
                Image(uiImage: ink)
                    .resizable()
            }
        }
    }
}

/// The system share sheet, for sending exported files to Files, Mail,
/// AirDrop, Notes and so on.
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// A file ready to share.
struct ExportedFile: Identifiable {
    let id = UUID()
    let url: URL
}

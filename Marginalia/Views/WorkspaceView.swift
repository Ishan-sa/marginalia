import SwiftUI

enum WorkspaceMode: String, CaseIterable, Identifiable {
    case arrange = "Arrange"
    case connect = "Connect"
    case ink = "Ink"
    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .arrange: "hand.point.up.left"
        case .connect: "point.3.connected.trianglepath.dotted"
        case .ink: "pencil.tip"
        }
    }
}

/// Right side: a large canvas of cards, connecting lines and ink that can be
/// panned and zoomed.
struct WorkspaceView: View {
    var session: ProjectSession

    @State private var mode: WorkspaceMode = .arrange
    @State private var inkTool: InkTool = .black
    @State private var scale: CGFloat = 0.85
    @State private var baseScale: CGFloat = 0.85
    @State private var offset: CGSize = .zero
    @State private var baseOffset: CGSize = .zero
    @State private var zoomAnchor: CGPoint?
    @State private var linkSource: UUID?
    @State private var dragOffsets: [UUID: CGSize] = [:]
    @State private var viewSize: CGSize = .zero
    @State private var didInitialFit = false

    private static let canvasSpace = "workspace-canvas"
    private let scaleRange: ClosedRange<CGFloat> = 0.3...2.5

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                background
                canvas
                    .scaleEffect(scale, anchor: .topLeading)
                    .offset(offset)
                InkCanvas(drawing: session.project.workspace.drawing,
                          drawingRevision: session.drawingRevision,
                          isActive: mode == .ink,
                          tool: inkTool,
                          scale: scale,
                          offset: offset,
                          onChange: { session.updateDrawing($0) })
                    .frame(width: geo.size.width, height: geo.size.height)
                    .allowsHitTesting(mode == .ink)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .clipped()
            .onAppear {
                viewSize = geo.size
                if !didInitialFit {
                    didInitialFit = true
                    fitToCards(animated: false)
                }
                reportCenter()
            }
            .onChange(of: geo.size) { _, size in
                viewSize = size
                reportCenter()
            }
            .dropDestination(for: String.self) { items, location in
                handleDrop(items, at: location)
            }
        }
        .overlay(alignment: .top) { toolbar.padding(.top, 10) }
        .overlay(alignment: .bottomTrailing) { zoomControls.padding(14) }
        .overlay(alignment: .bottomLeading) { undoControls.padding(14) }
        .overlay { emptyHint }
        .task(id: session.pulsingCardID) {
            guard session.pulsingCardID != nil else { return }
            try? await Task.sleep(for: .milliseconds(700))
            session.pulsingCardID = nil
        }
        .onChange(of: mode) { _, _ in linkSource = nil }
        .onChange(of: session.focusRequest) { _, request in
            if let request { center(on: request.cardID) }
        }
    }

    // MARK: Layers

    private var background: some View {
        Color(uiColor: .systemGroupedBackground)
            .contentShape(Rectangle())
            .gesture(panGesture)
            .simultaneousGesture(zoomGesture)
            .onTapGesture(count: 2) { location in
                guard mode != .ink else { return }
                session.addNote(at: canvasPoint(fromView: location))
            }
            .onTapGesture {
                linkSource = nil
                endEditing()
            }
    }

    private var canvas: some View {
        let positions = livePositions
        return ZStack(alignment: .topLeading) {
            DotGrid()
                .allowsHitTesting(false)
            LinksLayer(links: session.links, positions: positions)
                .allowsHitTesting(false)
            ForEach(session.cards) { card in
                cardView(card)
                    .position(positions[card.id] ?? card.position)
            }
        }
        .frame(width: Workspace.size.width, height: Workspace.size.height, alignment: .topLeading)
        .coordinateSpace(.named(Self.canvasSpace))
    }

    private var livePositions: [UUID: CGPoint] {
        var result: [UUID: CGPoint] = [:]
        for card in session.cards {
            let d = dragOffsets[card.id] ?? .zero
            result[card.id] = CGPoint(x: card.x + d.width, y: card.y + d.height)
        }
        return result
    }

    private func cardView(_ card: Card) -> some View {
        CardView(card: card,
                 sourceLabel: card.anchor.map(session.sourceLabel(for:)),
                 isLinkSource: linkSource == card.id,
                 isPulsing: session.pulsingCardID == card.id,
                 isEditable: mode == .arrange,
                 onCommitText: { session.updateCardText(card.id, $0) })
            .onTapGesture { tapped(card) }
            .gesture(cardDrag(card))
            .contextMenu { cardMenu(card) }
            .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder
    private func cardMenu(_ card: Card) -> some View {
        if let anchor = card.anchor {
            Button { session.reveal(anchor) } label: {
                Label("Go to Source", systemImage: "arrow.uturn.backward")
            }
        }
        Menu {
            ForEach(MarkColor.allCases) { color in
                Button(color.name) { session.setCardColor(card.id, color) }
            }
        } label: {
            Label("Colour", systemImage: "paintpalette")
        }
        Button {
            mode = .connect
            linkSource = card.id
        } label: {
            Label("Connect to…", systemImage: "point.3.connected.trianglepath.dotted")
        }
        if session.links.contains(where: { $0.from == card.id || $0.to == card.id }) {
            Button { session.removeLinks(for: card.id) } label: {
                Label("Remove Connections", systemImage: "scissors")
            }
        }
        Divider()
        Button(role: .destructive) { session.deleteCard(card.id) } label: {
            Label("Delete Card", systemImage: "trash")
        }
    }

    // MARK: Interaction

    private func tapped(_ card: Card) {
        switch mode {
        case .connect:
            if let source = linkSource {
                if source != card.id { session.toggleLink(source, card.id) }
                linkSource = nil
            } else {
                linkSource = card.id
            }
        case .arrange:
            if let anchor = card.anchor { session.reveal(anchor) }
        case .ink:
            break
        }
    }

    private func cardDrag(_ card: Card) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .named(Self.canvasSpace))
            .onChanged { value in
                guard mode != .ink else { return }
                dragOffsets[card.id] = value.translation
            }
            .onEnded { value in
                guard mode != .ink else { return }
                dragOffsets[card.id] = nil
                session.moveCard(card.id, to: CGPoint(x: card.x + value.translation.width,
                                                      y: card.y + value.translation.height))
            }
    }

    private var panGesture: some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                guard zoomAnchor == nil else { return }
                offset = CGSize(width: baseOffset.width + value.translation.width,
                                height: baseOffset.height + value.translation.height)
            }
            .onEnded { _ in
                baseOffset = offset
                reportCenter()
            }
    }

    private var zoomGesture: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                if zoomAnchor == nil {
                    zoomAnchor = canvasPoint(fromView: value.startLocation, scale: baseScale, offset: baseOffset)
                }
                guard let anchor = zoomAnchor else { return }
                let newScale = (baseScale * value.magnification).clamped(to: scaleRange)
                scale = newScale
                offset = CGSize(width: value.startLocation.x - anchor.x * newScale,
                                height: value.startLocation.y - anchor.y * newScale)
            }
            .onEnded { _ in
                baseScale = scale
                baseOffset = offset
                zoomAnchor = nil
                reportCenter()
            }
    }

    private func handleDrop(_ items: [String], at location: CGPoint) -> Bool {
        guard let text = items.first?.normalizedExcerpt, !text.isEmpty else { return false }
        let point = canvasPoint(fromView: location)
        // Text dragged out of the reader becomes a linked excerpt; anything
        // else (from another app) becomes a note.
        if let selected = session.currentSelection?.string?.normalizedExcerpt, selected == text {
            session.excerptSelection(at: point)
        } else {
            session.addNote(at: point, text: text)
        }
        return true
    }

    // MARK: Geometry

    private func canvasPoint(fromView p: CGPoint) -> CGPoint {
        canvasPoint(fromView: p, scale: scale, offset: offset)
    }

    private func canvasPoint(fromView p: CGPoint, scale: CGFloat, offset: CGSize) -> CGPoint {
        CGPoint(x: (p.x - offset.width) / scale, y: (p.y - offset.height) / scale)
    }

    private func reportCenter() {
        session.workspaceVisibleCenter = canvasPoint(fromView: CGPoint(x: viewSize.width / 2,
                                                                     y: viewSize.height / 2))
    }

    private func zoom(by factor: CGFloat) {
        let center = CGPoint(x: viewSize.width / 2, y: viewSize.height / 2)
        let anchor = canvasPoint(fromView: center)
        let newScale = (scale * factor).clamped(to: scaleRange)
        withAnimation(.easeOut(duration: 0.2)) {
            scale = newScale
            offset = CGSize(width: center.x - anchor.x * newScale, height: center.y - anchor.y * newScale)
        }
        baseScale = scale
        baseOffset = offset
        reportCenter()
    }

    /// Pans (keeping the zoom) so a card sits in the middle of the view.
    private func center(on cardID: UUID) {
        guard let card = session.card(cardID), viewSize.width > 0 else { return }
        let newOffset = CGSize(width: viewSize.width / 2 - card.x * scale,
                               height: viewSize.height / 2 - card.y * scale)
        withAnimation(.easeInOut(duration: 0.35)) { offset = newOffset }
        baseOffset = newOffset
        reportCenter()
    }

    /// Zooms and pans so every card is on screen.
    private func fitToCards(animated: Bool = true) {
        guard viewSize.width > 0 else { return }
        let cards = session.cards
        let rect: CGRect
        if cards.isEmpty {
            rect = CGRect(x: 0, y: 0, width: viewSize.width / 0.85, height: viewSize.height / 0.85)
        } else {
            let xs = cards.map(\.x), ys = cards.map(\.y)
            rect = CGRect(x: xs.min()! - 170, y: ys.min()! - 110,
                          width: xs.max()! - xs.min()! + 340, height: ys.max()! - ys.min()! + 220)
        }
        let fitted = min(viewSize.width / rect.width, (viewSize.height - 60) / rect.height)
            .clamped(to: 0.35...1.1)
        let newOffset = CGSize(width: (viewSize.width - rect.width * fitted) / 2 - rect.minX * fitted,
                               height: (viewSize.height + 50 - rect.height * fitted) / 2 - rect.minY * fitted)
        if animated {
            withAnimation(.easeInOut(duration: 0.3)) { scale = fitted; offset = newOffset }
        } else {
            scale = fitted
            offset = newOffset
        }
        baseScale = fitted
        baseOffset = newOffset
        reportCenter()
    }

    private func endEditing() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    // MARK: Chrome

    private var toolbar: some View {
        FloatingBar {
            Picker("Mode", selection: $mode) {
                ForEach(WorkspaceMode.allCases) { mode in
                    Image(systemName: mode.symbol)
                        .accessibilityLabel(mode.rawValue)
                        .tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 132)
            .help("Arrange, connect, or draw")

            if mode == .ink {
                ForEach(InkTool.allCases) { tool in
                    Button { inkTool = tool } label: {
                        Image(systemName: tool.symbol)
                            .foregroundStyle(tool.tint)
                            .frame(width: 28, height: 28)
                            .background(inkTool == tool ? Color.accentColor.opacity(0.18) : .clear,
                                        in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tool.rawValue.capitalized)
                }
            } else {
                Text(modeHint)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()
            }

            Divider().frame(height: 22)
            Button { session.addNote() } label: {
                Image(systemName: "note.text.badge.plus")
            }
            .accessibilityLabel("Add Note")
            .help("Add a note")
        }
    }

    private var undoControls: some View {
        FloatingBar {
            Button { session.undo() } label: {
                Image(systemName: "arrow.uturn.backward")
            }
            .disabled(!session.canUndo)
            .keyboardShortcut("z", modifiers: .command)
            .accessibilityLabel("Undo")
            .help("Undo (⌘Z)")
            Button { session.redo() } label: {
                Image(systemName: "arrow.uturn.forward")
            }
            .disabled(!session.canRedo)
            .keyboardShortcut("z", modifiers: [.command, .shift])
            .accessibilityLabel("Redo")
            .help("Redo (⇧⌘Z)")
        }
    }

    private var modeHint: String {
        switch mode {
        case .arrange: "Drag cards · tap to jump"
        case .connect: linkSource == nil ? "Tap a card…" : "…then another"
        case .ink: ""
        }
    }

    private var zoomControls: some View {
        FloatingBar {
            Button { zoom(by: 1 / 1.25) } label: { Image(systemName: "minus") }
            Text("\(Int((scale * 100).rounded()))%")
                .font(.footnote.monospacedDigit())
                .frame(minWidth: 44)
            Button { zoom(by: 1.25) } label: { Image(systemName: "plus") }
            Divider().frame(height: 18)
            Button("Fit") { fitToCards() }
        }
    }

    @ViewBuilder
    private var emptyHint: some View {
        if session.cards.isEmpty && session.project.workspace.drawing.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "rectangle.on.rectangle.angled")
                    .font(.largeTitle)
                Text("Your workspace")
                    .font(.headline)
                Text("Select text in a document and tap Excerpt,\nor double-tap here to add a note.")
                    .multilineTextAlignment(.center)
                    .font(.subheadline)
            }
            .foregroundStyle(.secondary)
            .allowsHitTesting(false)
        }
    }
}

// MARK: - Layers

private struct DotGrid: View {
    var body: some View {
        Canvas { context, size in
            var path = Path()
            let step: CGFloat = 40
            var y: CGFloat = step
            while y < size.height {
                var x: CGFloat = step
                while x < size.width {
                    path.addEllipse(in: CGRect(x: x - 1.2, y: y - 1.2, width: 2.4, height: 2.4))
                    x += step
                }
                y += step
            }
            context.fill(path, with: .color(.secondary.opacity(0.25)))
        }
    }
}

struct LinksLayer: View {
    let links: [CardLink]
    let positions: [UUID: CGPoint]

    var body: some View {
        Canvas { context, _ in
            for link in links {
                guard let a = positions[link.from], let b = positions[link.to] else { continue }
                var path = Path()
                path.move(to: a)
                let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 - 30)
                path.addQuadCurve(to: b, control: mid)
                // Named colour rather than .accentColor, so exports (which
                // render outside the app's tint) match the screen.
                context.stroke(path, with: .color(Color("AccentColor").opacity(0.65)),
                               style: StrokeStyle(lineWidth: 3, lineCap: .round))
            }
        }
    }
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}

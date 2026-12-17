import SwiftUI
import PDFKit
import Observation

/// A spot in a document: a page and a height on it, in PDF page space
/// (y grows upward from the bottom of the page).
struct DocPoint: Equatable {
    var page: Int
    var y: CGFloat
}

/// What a finished squeeze hands to the document pane: the passage that
/// stays above the fold, the passage below it, and where the fold sits.
struct Squeeze {
    let top: DocPoint
    let bottom: DocPoint
    let upperHeight: CGFloat
}

/// The two edges of a fold, kept up to date as either pane scrolls. Only the
/// fold band watches it, so scrolling doesn't redraw the whole pane.
@MainActor
@Observable
final class FoldEdges {
    var top: DocPoint
    var bottom: DocPoint

    init(top: DocPoint, bottom: DocPoint) {
        self.top = top
        self.bottom = bottom
    }
}

/// A folded reader: the upper pane, then the band, then the lower pane.
struct FoldState: Equatable {
    var upperHeight: CGFloat
    var upperJump: PageJump
    let edges: FoldEdges

    static func == (a: FoldState, b: FoldState) -> Bool {
        a.upperHeight == b.upperHeight && a.upperJump == b.upperJump && a.edges === b.edges
    }
}

// MARK: - Measuring a document

/// Positions along a document as one long strip, top to bottom, in points.
struct DocumentStrip {
    let pageHeights: [CGFloat]
    let pageWidths: [CGFloat]
    private let starts: [CGFloat]

    init(_ document: PDFDocument) {
        var heights: [CGFloat] = [], widths: [CGFloat] = []
        for i in 0..<document.pageCount {
            let b = document.page(at: i)?.bounds(for: .cropBox) ?? .zero
            heights.append(b.height)
            widths.append(b.width)
        }
        pageHeights = heights
        pageWidths = widths
        var running: CGFloat = 0
        starts = heights.map { h in defer { running += h }; return running }
    }

    /// Distance from the top of the document.
    func offset(of point: DocPoint) -> CGFloat {
        guard starts.indices.contains(point.page) else { return 0 }
        return starts[point.page] + (pageHeights[point.page] - point.y)
    }

    /// The page slices between two points, top to bottom: (page, top and
    /// bottom of the slice in page space).
    func slices(from top: DocPoint, to bottom: DocPoint) -> [(page: Int, from: CGFloat, to: CGFloat)] {
        guard offset(of: top) < offset(of: bottom),
              pageHeights.indices.contains(top.page), pageHeights.indices.contains(bottom.page) else { return [] }
        var result: [(Int, CGFloat, CGFloat)] = []
        for page in top.page...bottom.page {
            let upper = page == top.page ? top.y : pageHeights[page]
            let lower = page == bottom.page ? bottom.y : 0
            if upper > lower { result.append((page, upper, lower)) }
        }
        return result
    }
}

// MARK: - The live squeeze

/// Shown over the reader while she squeezes: the page above her top finger
/// rides down with it, the page below her lower finger rides up, and what's
/// between them is pressed flat like a closing accordion.
final class SqueezeOverlay: UIView {
    private let image: CGImage
    private let top0: CGFloat
    private let bottom0: CGFloat
    private let upper = CALayer()
    private let middle = CALayer()
    private let lower = CALayer()
    private let folds = CAGradientLayer()
    private(set) var topY: CGFloat
    private(set) var bottomY: CGFloat

    /// How flat the middle is: 1 untouched, near 0 fully squeezed.
    var ratio: CGFloat { (bottomY - topY) / max(bottom0 - top0, 1) }

    init?(snapshotOf view: UIView, topY: CGFloat, bottomY: CGFloat) {
        let rendered = UIGraphicsImageRenderer(bounds: view.bounds).image { _ in
            view.drawHierarchy(in: view.bounds, afterScreenUpdates: false)
        }
        guard let cg = rendered.cgImage else { return nil }
        image = cg
        top0 = topY
        bottom0 = bottomY
        self.topY = topY
        self.bottomY = bottomY
        super.init(frame: view.bounds)
        backgroundColor = .secondarySystemBackground
        isUserInteractionEnabled = false
        let h = view.bounds.height
        for (layer, from, to) in [(upper, 0, topY), (middle, topY, bottomY), (lower, bottomY, h)] {
            layer.contents = cg
            layer.contentsGravity = .resize
            layer.contentsRect = CGRect(x: 0, y: from / h, width: 1, height: max(to - from, 0) / h)
            layer.masksToBounds = true
            self.layer.addSublayer(layer)
        }
        // Alternating light and dark bands read as paper folding.
        let light = UIColor.white.withAlphaComponent(0.0).cgColor
        let dark = UIColor.black.withAlphaComponent(0.35).cgColor
        folds.colors = Array(repeating: [light, dark], count: 6).flatMap { $0 }
        folds.opacity = 0
        middle.addSublayer(folds)
        update(topY: topY, bottomY: bottomY)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func update(topY: CGFloat, bottomY: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        place(topY: topY, bottomY: bottomY)
        CATransaction.commit()
    }

    private func place(topY: CGFloat, bottomY: CGFloat) {
        self.topY = topY
        self.bottomY = max(bottomY, topY + 2)
        let w = bounds.width
        upper.frame = CGRect(x: 0, y: self.topY - top0, width: w, height: top0)
        middle.frame = CGRect(x: 0, y: self.topY, width: w, height: self.bottomY - self.topY)
        lower.frame = CGRect(x: 0, y: self.bottomY, width: w, height: bounds.height - bottom0)
        folds.frame = middle.bounds
        folds.opacity = Float(min(1, (1 - ratio) * 1.4))
    }

    /// Springs back to the untouched page, then removes itself.
    func cancel() {
        CATransaction.begin()
        CATransaction.setAnimationDuration(0.22)
        CATransaction.setCompletionBlock { [weak self] in self?.removeFromSuperview() }
        place(topY: top0, bottomY: bottom0)
        CATransaction.commit()
    }

    func fadeAway() {
        UIView.animate(withDuration: 0.2, delay: 0.05) { self.alpha = 0 } completion: { _ in
            self.removeFromSuperview()
        }
    }
}

// MARK: - The fold band

/// The band between the panes of a folded reader: everything hidden between
/// them, squashed flat, with a label. Tap it to open the fold.
struct FoldBand: View {
    let document: PDFDocument
    let strip: DocumentStrip
    let edges: FoldEdges
    var onUnfold: () -> Void

    var body: some View {
        let slices = strip.slices(from: edges.top, to: edges.bottom)
        ZStack {
            FoldImage(document: document, strip: strip, top: edges.top, bottom: edges.bottom)
            Text(label(slices))
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(.regularMaterial, in: Capsule())
        }
        .frame(maxWidth: .infinity)
        .background(Color(uiColor: .secondarySystemBackground))
        .overlay(alignment: .top) { Divider() }
        .overlay(alignment: .bottom) { Divider() }
        .contentShape(Rectangle())
        .onTapGesture(perform: onUnfold)
        .gesture(MagnifyGesture().onEnded { if $0.magnification > 1.3 { onUnfold() } })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label(slices))
        .accessibilityHint("Opens the fold")
        .accessibilityAddTraits(.isButton)
    }

    private func label(_ slices: [(page: Int, from: CGFloat, to: CGFloat)]) -> String {
        guard let first = slices.first, let last = slices.last else { return "Panes overlap · tap to unfold" }
        let a = document.pageLabel(at: first.page), b = document.pageLabel(at: last.page)
        return first.page == last.page ? "Folded within p. \(a)" : "pp. \(a)–\(b) folded"
    }
}

/// Draws the hidden passage squeezed into the band, with fold shading.
private struct FoldImage: UIViewRepresentable {
    let document: PDFDocument
    let strip: DocumentStrip
    let top: DocPoint
    let bottom: DocPoint

    func makeUIView(context: Context) -> FoldImageView { FoldImageView() }

    func updateUIView(_ view: FoldImageView, context: Context) {
        view.document = document
        view.strip = strip
        view.range = (top, bottom)
        view.setNeedsDisplay()
    }
}

final class FoldImageView: UIView {
    var document: PDFDocument?
    var strip: DocumentStrip?
    var range: (DocPoint, DocPoint)?
    private var thumbnails: [Int: UIImage] = [:]

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        contentMode = .redraw
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func draw(_ rect: CGRect) {
        guard let document, let strip, let (top, bottom) = range,
              let cg = UIGraphicsGetCurrentContext() else { return }
        let slices = strip.slices(from: top, to: bottom)
        let total = slices.reduce(0) { $0 + ($1.from - $1.to) }
        guard total > 0 else { return }

        let inset: CGFloat = 4
        let band = bounds.insetBy(dx: 0, dy: inset)
        var y = band.minY
        for slice in slices {
            let height = (slice.from - slice.to) / total * band.height
            defer { y += height }
            guard height >= 0.5, let image = thumbnail(slice.page, in: document),
                  let cgImage = image.cgImage else { continue }
            let pageHeight = strip.pageHeights[slice.page]
            // Roughly as wide as the page shows in the reader, centred.
            let width = min(bounds.width - 24, bounds.width * 0.92)
            let x = (bounds.width - width) / 2
            let scale = CGFloat(cgImage.height) / pageHeight
            let crop = CGRect(x: 0, y: (pageHeight - slice.from) * scale,
                              width: CGFloat(cgImage.width), height: (slice.from - slice.to) * scale)
            guard let piece = cgImage.cropping(to: crop.integral) else { continue }
            UIImage(cgImage: piece).draw(in: CGRect(x: x, y: y, width: width, height: height))
        }

        // Accordion shading: alternating dark and light creases.
        let creases = max(4, min(12, Int(bounds.width / 60)))
        let creaseHeight = band.height / CGFloat(creases)
        let space = CGColorSpaceCreateDeviceRGB()
        let colors = [UIColor.black.withAlphaComponent(0.22).cgColor,
                      UIColor.white.withAlphaComponent(0.12).cgColor] as CFArray
        guard let gradient = CGGradient(colorsSpace: space, colors: colors, locations: [0, 1]) else { return }
        for i in 0..<creases {
            let y0 = band.minY + CGFloat(i) * creaseHeight
            let flip = i.isMultiple(of: 2)
            cg.saveGState()
            cg.clip(to: CGRect(x: 0, y: y0, width: bounds.width, height: creaseHeight))
            cg.drawLinearGradient(gradient,
                                  start: CGPoint(x: 0, y: flip ? y0 : y0 + creaseHeight),
                                  end: CGPoint(x: 0, y: flip ? y0 + creaseHeight : y0), options: [])
            cg.restoreGState()
        }
    }

    private func thumbnail(_ index: Int, in document: PDFDocument) -> UIImage? {
        if let cached = thumbnails[index] { return cached }
        guard let page = document.page(at: index) else { return nil }
        let b = page.bounds(for: .cropBox)
        let width: CGFloat = 600
        let image = page.thumbnail(of: CGSize(width: width, height: width * b.height / max(b.width, 1)), for: .cropBox)
        // Keep memory in check on long folds.
        if thumbnails.count > 40 { thumbnails.removeAll() }
        thumbnails[index] = image
        return image
    }
}

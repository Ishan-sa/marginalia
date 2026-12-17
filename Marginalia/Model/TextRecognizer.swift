import CoreText
import ImageIO
import PDFKit
import UIKit
import Vision

/// Reads the words in photos and scanned pages with Apple's on-device text
/// recognition, and lays them over the page as invisible text, the way
/// scanning apps make a "searchable PDF". The page looks exactly the same,
/// but its text can be selected, highlighted, excerpted and searched.
enum TextRecognizer {
    /// One recognized word, with its box in the image's coordinate space
    /// (points, origin top-left).
    struct Word: Equatable {
        let text: String
        let box: CGRect
    }

    /// Longest side scanned pages and photos are kept at. Enough for small
    /// print to stay sharp without huge files.
    static let maxPixelSide: CGFloat = 2600

    // MARK: Recognition

    /// The words in an image, in reading order.
    static func words(in image: CGImage) throws -> [Word] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        try VNImageRequestHandler(cgImage: image, orientation: .up).perform([request])

        let size = CGSize(width: image.width, height: image.height)
        var words: [Word] = []
        for line in request.results ?? [] {
            guard let candidate = line.topCandidates(1).first else { continue }
            let string = candidate.string
            var index = string.startIndex
            // Split the line into words so each sits over its own ink; that
            // keeps highlights lined up with what the user sees.
            for token in string.split(whereSeparator: \.isWhitespace) {
                guard let range = string.range(of: token, range: index..<string.endIndex) else { continue }
                index = range.upperBound
                let normalized = (try? candidate.boundingBox(for: range))?.boundingBox ?? line.boundingBox
                words.append(Word(text: String(token), box: imageRect(normalized, in: size)))
            }
        }
        return words
    }

    /// Vision boxes are normalized with the origin bottom-left.
    private static func imageRect(_ box: CGRect, in size: CGSize) -> CGRect {
        CGRect(x: box.minX * size.width,
               y: (1 - box.maxY) * size.height,
               width: box.width * size.width,
               height: box.height * size.height)
    }

    // MARK: Building searchable PDFs

    /// A page per image, each carrying an invisible text layer.
    static func searchablePDF(from images: [UIImage]) -> Data {
        let pages = images.compactMap { image -> (CGImage, [Word])? in
            guard let cg = uprightImage(image) else { return nil }
            return (cg, (try? words(in: cg)) ?? [])
        }
        return pdf(pages: pages)
    }

    /// Whether the page has no text of its own (a scan or photo).
    static func needsRecognition(_ page: PDFPage) -> Bool {
        (page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Adds a text layer to every page that has none. Returns nil if every
    /// page already has text, or none of the scans held any words.
    static func addingTextLayer(to document: PDFDocument) -> Data? {
        let missing = (0..<document.pageCount).filter { i in
            document.page(at: i).map(needsRecognition) ?? false
        }
        guard !missing.isEmpty else { return nil }

        var foundText = false
        for index in missing {
            guard let page = document.page(at: index),
                  let image = pageImage(page) else { continue }
            let words = (try? words(in: image)) ?? []
            guard !words.isEmpty,
                  let rebuilt = PDFDocument(data: pdf(pages: [(image, words)]))?.page(at: 0) else { continue }
            document.removePage(at: index)
            document.insert(rebuilt, at: index)
            foundText = true
        }
        return foundText ? document.dataRepresentation() : nil
    }

    /// Draws each image on a page as wide as US Letter, with its words as
    /// invisible text on top.
    static func pdf(pages: [(CGImage, [Word])]) -> Data {
        let width = DocumentConverter.paper.width
        let format = UIGraphicsPDFRendererFormat()
        return UIGraphicsPDFRenderer(bounds: DocumentConverter.paper, format: format).pdfData { context in
            for (original, words) in pages {
                let image = jpegBacked(original)
                let scale = width / CGFloat(max(image.width, 1))
                let bounds = CGRect(x: 0, y: 0, width: width, height: CGFloat(image.height) * scale)
                context.beginPage(withBounds: bounds, pageInfo: [:])
                let cg = context.cgContext
                // UIKit's PDF context is flipped; CGImage draws bottom-up.
                cg.saveGState()
                cg.translateBy(x: 0, y: bounds.height)
                cg.scaleBy(x: 1, y: -1)
                cg.draw(image, in: bounds)
                cg.restoreGState()

                cg.setTextDrawingMode(.invisible)
                for word in words {
                    let box = word.box.applying(CGAffineTransform(scaleX: scale, y: scale))
                    drawInvisible(word.text, in: box, context: cg)
                }
            }
        }
    }

    /// Draws `text` stretched to fill `box`, so selecting it lights up the
    /// right part of the page.
    private static func drawInvisible(_ text: String, in box: CGRect, context cg: CGContext) {
        guard box.width > 0.5, box.height > 0.5 else { return }
        let font = CTFontCreateWithName("Helvetica" as CFString, box.height * 0.82, nil)
        // Width of the word alone sets the stretch; a real space glyph after
        // it lets PDF readers see where words end.
        let wordLine = CTLineCreateWithAttributedString(
            NSAttributedString(string: text, attributes: [.font: font]))
        var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(wordLine, &ascent, &descent, &leading))
        guard width > 0 else { return }
        let line = CTLineCreateWithAttributedString(
            NSAttributedString(string: text + " ", attributes: [.font: font]))

        cg.saveGState()
        // Baseline near the bottom of the box, text drawn upright in the
        // flipped context.
        cg.translateBy(x: box.minX, y: box.maxY - descent)
        cg.scaleBy(x: box.width / width, y: -1)
        cg.textPosition = .zero
        CTLineDraw(line, cg)
        cg.restoreGState()
    }

    // MARK: Images

    /// The image turned upright (photos carry a rotation flag) and kept to a
    /// sensible size.
    static func uprightImage(_ image: UIImage) -> CGImage? {
        let longest = max(image.size.width, image.size.height)
        guard longest > 0 else { return nil }
        let scale = min(1, maxPixelSide / (longest * image.scale)) * image.scale
        let size = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            UIColor.white.setFill()
            UIRectFill(CGRect(origin: .zero, size: size))
            image.draw(in: CGRect(origin: .zero, size: size))
        }.cgImage
    }

    /// Re-encodes as JPEG so the PDF stores a compressed photo rather than
    /// raw pixels (Quartz passes JPEG data straight through).
    private static func jpegBacked(_ image: CGImage) -> CGImage {
        guard let data = UIImage(cgImage: image).jpegData(compressionQuality: 0.72),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let jpeg = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return image }
        return jpeg
    }

    /// A scanned page as an image sharp enough to read small print.
    private static func pageImage(_ page: PDFPage) -> CGImage? {
        let bounds = page.bounds(for: .mediaBox)
        let rotated = page.rotation % 180 != 0
        let size = rotated ? CGSize(width: bounds.height, height: bounds.width) : bounds.size
        let longest = max(size.width, size.height)
        guard longest > 0 else { return nil }
        let scale = maxPixelSide / longest
        let target = CGSize(width: size.width * scale, height: size.height * scale)
        return uprightImage(page.thumbnail(of: target, for: .mediaBox))
    }
}

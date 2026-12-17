import Foundation
import PDFKit
import UIKit
import UniformTypeIdentifiers
import WebKit

/// Turns anything Marginalia can import into a PDF, so highlighting,
/// excerpts and search work the same for every document.
///
/// - PDF: used as is.
/// - Word, PowerPoint, Excel, Pages, Keynote, Numbers: on iPad, rendered by
///   WebKit's built-in document viewer, then printed to PDF. On the Mac,
///   Word and PowerPoint files are laid out by Marginalia from their XML.
/// - Plain text, Markdown, RTF, HTML: laid out with UIKit's print system,
///   so the text stays selectable and searchable.
/// - Images: one page per image, scaled to fit, with the words read by
///   on-device text recognition so photos of handouts can be searched.
/// - Scanned PDFs: pages with no text get the same text layer.
@MainActor
enum DocumentConverter {
    enum Kind: Equatable {
        case pdf, office, plainText, richText, html, image
    }

    enum ConversionError: LocalizedError {
        case unsupported(String)
        case unreadable(String)
        case renderedEmpty(String)

        var errorDescription: String? {
            switch self {
            case .unsupported(let name):
                "“\(name)” isn't a type Marginalia can open. Try exporting it as a PDF first."
            case .unreadable(let name):
                "“\(name)” couldn't be read."
            case .renderedEmpty(let name):
                "“\(name)” couldn't be converted on this device. Try saving it as a PDF from the app that made it."
            }
        }
    }

    /// File types offered in the import picker.
    static let importableTypes: [UTType] = {
        var types: [UTType] = [.pdf, .image, .plainText, .rtf, .rtfd, .html]
        let identifiers = [
            "net.daringfireball.markdown",
            "org.openxmlformats.wordprocessingml.document",   // .docx
            "com.microsoft.word.doc",                          // .doc
            "org.openxmlformats.presentationml.presentation", // .pptx
            "com.microsoft.powerpoint.ppt",                    // .ppt
            "org.openxmlformats.spreadsheetml.sheet",          // .xlsx
            "com.microsoft.excel.xls",                         // .xls
            "com.apple.iwork.pages.sffpages",
            "com.apple.iwork.keynote.sffkey",
            "com.apple.iwork.numbers.sffnumbers"
        ]
        types += identifiers.compactMap { UTType($0) }
        return types
    }()

    static func kind(of url: URL) -> Kind? {
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "pdf": return .pdf
        case "doc", "docx", "ppt", "pptx", "xls", "xlsx", "pages", "key", "numbers": return .office
        case "txt", "text", "md", "markdown": return .plainText
        case "rtf", "rtfd": return .richText
        case "htm", "html": return .html
        default: break
        }
        guard let type = UTType(filenameExtension: ext) else { return nil }
        if type.conforms(to: .pdf) { return .pdf }
        if type.conforms(to: .image) { return .image }
        if type.conforms(to: .html) { return .html }
        if type.conforms(to: .rtf) { return .richText }
        if type.conforms(to: .plainText) { return .plainText }
        return nil
    }

    /// PDF data for the file at `url`. The file must already be readable
    /// (security-scoped access started by the caller).
    static func pdfData(for url: URL) async throws -> Data {
        let name = url.lastPathComponent
        guard let kind = kind(of: url) else { throw ConversionError.unsupported(name) }

        let data: Data
        switch kind {
        case .pdf:
            guard let pdf = try? Data(contentsOf: url), PDFDocument(data: pdf) != nil else {
                throw ConversionError.unreadable(name)
            }
            return pdf
        case .plainText:
            guard let text = (try? String(contentsOf: url, encoding: .utf8))
                    ?? (try? String(contentsOf: url, encoding: .isoLatin1)) else {
                throw ConversionError.unreadable(name)
            }
            data = paginate(UISimpleTextPrintFormatter(attributedText: styled(text)))
        case .richText:
            let type: NSAttributedString.DocumentType = url.pathExtension.lowercased() == "rtfd" ? .rtfd : .rtf
            guard let text = try? NSAttributedString(url: url, options: [.documentType: type],
                                                     documentAttributes: nil) else {
                throw ConversionError.unreadable(name)
            }
            data = paginate(UISimpleTextPrintFormatter(attributedText: text))
        case .html:
            guard let html = try? String(contentsOf: url, encoding: .utf8) else {
                throw ConversionError.unreadable(name)
            }
            data = await paginateAfterLoading(UIMarkupTextPrintFormatter(markupText: html), page: paper.size,
                                              insets: UIEdgeInsets(top: 72, left: 72, bottom: 72, right: 72))
        case .image:
            guard let image = UIImage(contentsOfFile: url.path) else { throw ConversionError.unreadable(name) }
            return await searchablePDF(from: [image])
        case .office:
            data = try await officePDF(url)
        }

        // A document that came out with no text almost always means the
        // renderer couldn't read it.
        guard let pdf = PDFDocument(data: data), pdf.pageCount > 0,
              !(pdf.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ConversionError.renderedEmpty(name)
        }
        return data
    }

    /// Word, PowerPoint and friends. On iPad, WebKit's document viewer keeps
    /// the original layout. On the Mac (whose WebKit can't show Office files)
    /// or if WebKit fails, Word and PowerPoint are laid out from their XML,
    /// and as a last resort the bare text is read out.
    private static func officePDF(_ url: URL) async throws -> Data {
        #if !targetEnvironment(macCatalyst)
        if let data = try? await WebDocumentRenderer().render(fileURL: url),
           let pdf = PDFDocument(data: data),
           !(pdf.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return data
        }
        #endif
        switch url.pathExtension.lowercased() {
        case "docx":
            if let data = try? await wordPDF(url) { return data }
        case "pptx":
            if let data = try? PowerPointRenderer.pdf(from: Data(contentsOf: url)) { return data }
        default:
            break
        }
        guard let text = try? OfficeTextExtractor.attributedText(for: url) else {
            throw ConversionError.renderedEmpty(url.lastPathComponent)
        }
        return paginate(UISimpleTextPrintFormatter(attributedText: text))
    }

    /// A Word file laid out from its own XML, on its own page size.
    static func wordPDF(_ url: URL) async throws -> Data {
        let word = try WordHTMLConverter.convert(Data(contentsOf: url))
        let m = word.margins
        let data = await paginateAfterLoading(
            UIMarkupTextPrintFormatter(markupText: word.html), page: word.pageSize,
            insets: UIEdgeInsets(top: m.top, left: m.left, bottom: m.bottom, right: m.right))
        return trimmingTrailingBlankPages(data)
    }

    // MARK: Text recognition

    /// Photos as pages, with their words recognized off the main thread.
    static func searchablePDF(from images: [UIImage]) async -> Data {
        let boxed = UncheckedImages(images: images)
        return await Task.detached(priority: .userInitiated) {
            TextRecognizer.searchablePDF(from: boxed.images)
        }.value
    }

    /// For a PDF with scanned pages, a copy with their text recognized; nil
    /// when the PDF already has text everywhere (or the scans hold none).
    static func recognizingScannedPages(at url: URL) async -> Data? {
        await Task.detached(priority: .userInitiated) {
            guard let document = PDFDocument(url: url) else { return nil }
            return TextRecognizer.addingTextLayer(to: document)
        }.value
    }

    // MARK: Helpers

    nonisolated static let paper = CGRect(x: 0, y: 0, width: 612, height: 792)  // US Letter

    /// Lays out a print formatter onto pages (Letter with one-inch margins
    /// unless told otherwise).
    static func paginate(_ formatter: UIPrintFormatter, margin: CGFloat = 72) -> Data {
        paginate(formatter, page: paper.size,
                 insets: UIEdgeInsets(top: margin, left: margin, bottom: margin, right: margin))
    }

    static func paginate(_ formatter: UIPrintFormatter, page: CGSize, insets: UIEdgeInsets) -> Data {
        let renderer = printRenderer(formatter, page: page, insets: insets)
        return draw(renderer, page: page)
    }

    /// Like `paginate`, but first gives the formatter a moment to decode the
    /// pictures in its HTML; drawing straight away leaves them blank.
    static func paginateAfterLoading(_ formatter: UIPrintFormatter, page: CGSize,
                                     insets: UIEdgeInsets) async -> Data {
        let renderer = printRenderer(formatter, page: page, insets: insets)
        _ = renderer.numberOfPages  // starts layout and image loading
        try? await Task.sleep(for: .milliseconds(600))
        return draw(renderer, page: page)
    }

    private static func printRenderer(_ formatter: UIPrintFormatter, page: CGSize,
                                      insets: UIEdgeInsets) -> UIPrintPageRenderer {
        let paperRect = CGRect(origin: .zero, size: page)
        let renderer = UIPrintPageRenderer()
        renderer.addPrintFormatter(formatter, startingAtPageAt: 0)
        renderer.setValue(NSValue(cgRect: paperRect), forKey: "paperRect")
        renderer.setValue(NSValue(cgRect: paperRect.inset(by: insets)), forKey: "printableRect")
        return renderer
    }

    private static func draw(_ renderer: UIPrintPageRenderer, page: CGSize) -> Data {
        UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: page)).pdfData { context in
            let pages = renderer.numberOfPages
            renderer.prepare(forDrawingPages: NSRange(location: 0, length: pages))
            for page in 0..<pages {
                context.beginPage()
                renderer.drawPage(at: page, in: context.pdfContextBounds)
            }
        }
    }

    /// Print formatters sometimes end with an empty page; drop those.
    static func trimmingTrailingBlankPages(_ data: Data) -> Data {
        guard let pdf = PDFDocument(data: data) else { return data }
        var trimmed = false
        while pdf.pageCount > 1,
              let last = pdf.page(at: pdf.pageCount - 1),
              (last.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            pdf.removePage(at: pdf.pageCount - 1)
            trimmed = true
        }
        return trimmed ? (pdf.dataRepresentation() ?? data) : data
    }

    private static func styled(_ text: String) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 3
        paragraph.paragraphSpacing = 6
        return NSAttributedString(string: text, attributes: [
            .font: UIFont(name: "Georgia", size: 12) ?? .systemFont(ofSize: 12),
            .foregroundColor: UIColor.black,
            .paragraphStyle: paragraph
        ])
    }
}

/// Loads an Office or iWork file in an off-screen web view and prints it to
/// PDF.
@MainActor
private final class WebDocumentRenderer: NSObject, WKNavigationDelegate {
    private var webView: WKWebView?
    private var continuation: CheckedContinuation<Void, Error>?

    func render(fileURL: URL) async throws -> Data {
        // Work on a private copy so the web view may read its folder.
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("Convert-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let copy = folder.appendingPathComponent(fileURL.lastPathComponent)
        try FileManager.default.copyItem(at: fileURL, to: copy)

        let web = WKWebView(frame: DocumentConverter.paper)
        web.navigationDelegate = self
        webView = web
        // WebKit only reliably finishes loading a view that is in a window, so
        // park it, invisible, behind the app's content while it works.
        if let window = Self.hostWindow() {
            web.alpha = 0.01
            web.isUserInteractionEnabled = false
            window.insertSubview(web, at: 0)
        }
        defer {
            web.removeFromSuperview()
            webView = nil
        }

        let timeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(20))
            self?.finish(DocumentConverter.ConversionError.renderedEmpty(fileURL.lastPathComponent))
        }
        defer { timeout.cancel() }

        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            continuation = c
            web.loadFileURL(copy, allowingReadAccessTo: folder)
        }
        // The document viewer keeps laying out briefly after the load finishes.
        try await Task.sleep(for: .milliseconds(500))
        // Office documents carry their own page margins.
        let data = DocumentConverter.paginate(web.viewPrintFormatter(), margin: 18)
        return DocumentConverter.trimmingTrailingBlankPages(data)
    }

    private static func hostWindow() -> UIWindow? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.flatMap(\.windows).first { $0.isKeyWindow } ?? scenes.first?.windows.first
    }

    private func finish(_ error: Error?) {
        guard let c = continuation else { return }
        continuation = nil
        if let error { c.resume(throwing: error) } else { c.resume() }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish(nil) }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finish(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: Error) {
        finish(error)
    }
}

/// UIImage is safe to read from another thread once created.
private struct UncheckedImages: @unchecked Sendable {
    let images: [UIImage]
}

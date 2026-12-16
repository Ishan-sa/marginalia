import PDFKit

extension TextAnchor {
    /// Captures a PDFKit selection as page-relative character ranges.
    init?(selection: PDFSelection, documentID: UUID, in document: PDFDocument) {
        var ranges: [PageRange] = []
        for page in selection.pages {
            let pageIndex = document.index(for: page)
            guard pageIndex != NSNotFound else { continue }
            for i in 0..<selection.numberOfTextRanges(on: page) {
                let r = selection.range(at: i, on: page)
                if r.location != NSNotFound, r.length > 0 {
                    ranges.append(PageRange(pageIndex: pageIndex, location: r.location, length: r.length))
                }
            }
        }
        guard !ranges.isEmpty else { return nil }
        self.init(documentID: documentID, ranges: ranges.sorted {
            ($0.pageIndex, $0.location) < ($1.pageIndex, $1.location)
        })
    }

    /// Rebuilds the PDFKit selection this anchor points at.
    func selection(in document: PDFDocument) -> PDFSelection? {
        var result: PDFSelection?
        for r in ranges {
            guard r.pageIndex >= 0, r.pageIndex < document.pageCount,
                  let page = document.page(at: r.pageIndex),
                  let s = page.selection(for: NSRange(location: r.location, length: r.length))
            else { continue }
            if let existing = result {
                existing.add(s)
            } else {
                result = s
            }
        }
        return result
    }
}

extension PDFDocument {
    func pageLabel(at index: Int) -> String {
        if let label = page(at: index)?.label, !label.isEmpty { return label }
        return "\(index + 1)"
    }
}

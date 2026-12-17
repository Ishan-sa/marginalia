import SwiftUI
import PDFKit

/// State of the split reader's second pane.
struct SplitReader: Equatable {
    var documentID: UUID
    var jump: PageJump?
    var currentPage: Int
    /// Set when the split came from squeezing the page: the panes then sit
    /// either side of a fold instead of the page strip.
    var fold: FoldState?
}

/// The band between the two panes of a split reader: the pages squeezed out
/// of view, as thumbnails. Tapping one sends the lower pane there.
struct PageStrip: View {
    let document: PDFDocument
    let currentPage: Int
    let documents: [DocumentRef]
    let selectedDocumentID: UUID
    var onPickPage: (Int) -> Void
    var onPickDocument: (UUID) -> Void
    var onClose: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(documents) { doc in
                    Button { onPickDocument(doc.id) } label: {
                        if doc.id == selectedDocumentID {
                            Label(doc.title, systemImage: "checkmark")
                        } else {
                            Text(doc.title)
                        }
                    }
                }
            } label: {
                Image(systemName: "doc.on.doc")
                    .frame(width: 32, height: 32)
            }
            .help("Show another document below")

            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 6) {
                        ForEach(0..<document.pageCount, id: \.self) { index in
                            Thumbnail(document: document, index: index, isCurrent: index == currentPage)
                                .id(index)
                                .onTapGesture { onPickPage(index) }
                        }
                    }
                    .padding(.vertical, 6)
                }
                .onChange(of: currentPage) { _, page in
                    withAnimation { proxy.scrollTo(page, anchor: .center) }
                }
                .onAppear { proxy.scrollTo(currentPage, anchor: .center) }
            }

            Button(action: onClose) {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close split view")
        }
        .padding(.horizontal, 10)
        .frame(height: 92)
        .background(Color(uiColor: .secondarySystemBackground), ignoresSafeAreaEdges: [])
        .overlay(alignment: .top) { Divider() }
        .overlay(alignment: .bottom) { Divider() }
    }
}

private struct Thumbnail: View {
    let document: PDFDocument
    let index: Int
    let isCurrent: Bool

    var body: some View {
        VStack(spacing: 2) {
            if let page = document.page(at: index) {
                Image(uiImage: page.thumbnail(of: CGSize(width: 46, height: 60), for: .cropBox))
                    .resizable()
                    .scaledToFit()
                    .frame(width: 46, height: 60)
                    .background(Color.white)
                    .overlay(RoundedRectangle(cornerRadius: 3)
                        .strokeBorder(isCurrent ? Color.accentColor : Color.black.opacity(0.15),
                                      lineWidth: isCurrent ? 2.5 : 0.5))
            }
            Text(document.pageLabel(at: index))
                .font(.system(size: 9).monospacedDigit())
                .foregroundStyle(isCurrent ? Color.accentColor : .secondary)
        }
        .contentShape(Rectangle())
        .accessibilityLabel("Page \(document.pageLabel(at: index))")
    }
}

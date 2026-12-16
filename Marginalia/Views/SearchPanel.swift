import SwiftUI

/// Searches every document in the project; tap a result to jump there.
struct SearchPanel: View {
    var session: ProjectSession
    var onPick: () -> Void

    @State private var query = ""
    @State private var hits: [SearchHit] = []
    @State private var searched = false
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            List {
                if hits.isEmpty {
                    if searched {
                        ContentUnavailableView.search(text: query)
                    } else {
                        Text("Type at least two letters to search every document in this project.")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    ForEach(groupedTitles, id: \.self) { title in
                        Section("\(title) (\(hits.filter { $0.documentTitle == title }.count))") {
                            ForEach(hits.filter { $0.documentTitle == title }) { hit in
                                Button {
                                    session.reveal(hit.anchor)
                                    onPick()
                                } label: {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(highlighted(hit.snippet))
                                            .font(.callout)
                                            .lineLimit(3)
                                        Text("p. \(hit.pageLabel)")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Search all documents")
            .navigationTitle("Search")
            .navigationBarTitleDisplayMode(.inline)
            .task(id: query) {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
                hits = SearchEngine.search(query, in: session)
                searched = query.trimmingCharacters(in: .whitespaces).count >= 2
            }
        }
    }

    private var groupedTitles: [String] {
        var seen = Set<String>()
        return hits.map(\.documentTitle).filter { seen.insert($0).inserted }
    }

    private func highlighted(_ snippet: String) -> AttributedString {
        var text = AttributedString(snippet)
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return text }
        var searchStart = text.startIndex
        while let range = text[searchStart...].range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) {
            text[range].font = .callout.bold()
            text[range].backgroundColor = MarkColor.yellow.color.opacity(0.5)
            searchStart = range.upperBound
        }
        return text
    }
}

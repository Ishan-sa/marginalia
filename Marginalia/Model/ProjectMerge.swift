import Foundation
import PencilKit

/// Combines two edited copies of a project, for when an iPad and a Mac both
/// changed it before syncing (or iCloud reports a conflict).
///
/// It is a three-way merge against the last copy both sides agreed on
/// (`base`): whatever only one side changed is taken from that side, so
/// edits on both devices survive. Cards, highlights, links and documents are
/// merged one by one by their IDs; only when both sides changed the very
/// same item does `local` win. An item one side deleted and the other edited
/// is kept, so no work disappears. Ink from both sides is combined.
enum ProjectMerge {
    static func merge(base: Project?, local: Project, remote: Project) -> Project {
        guard let base else { return unionWithoutBase(local: local, remote: remote) }
        var result = local
        result.name = pick(base.name, local.name, remote.name)
        result.documents = mergeItems(base.documents, local.documents, remote.documents)
        result.highlights = mergeItems(base.highlights, local.highlights, remote.highlights)
        result.workspace.cards = mergeItems(base.workspace.cards, local.workspace.cards, remote.workspace.cards)
        let cardIDs = Set(result.workspace.cards.map(\.id))
        result.workspace.links = mergeItems(base.workspace.links, local.workspace.links, remote.workspace.links)
            .filter { cardIDs.contains($0.from) && cardIDs.contains($0.to) }
        result.workspace.drawing = mergeDrawing(base: base.workspace.drawing,
                                                local: local.workspace.drawing,
                                                remote: remote.workspace.drawing)
        result.modifiedAt = max(local.modifiedAt, remote.modifiedAt)
        return result
    }

    /// Without a common ancestor, keep everything from both copies.
    private static func unionWithoutBase(local: Project, remote: Project) -> Project {
        var result = local
        func union<T: Identifiable>(_ a: [T], _ b: [T]) -> [T] {
            let ids = Set(a.map(\.id))
            return a + b.filter { !ids.contains($0.id) }
        }
        result.documents = union(local.documents, remote.documents)
        result.highlights = union(local.highlights, remote.highlights)
        result.workspace.cards = union(local.workspace.cards, remote.workspace.cards)
        result.workspace.links = union(local.workspace.links, remote.workspace.links)
        result.workspace.drawing = mergeDrawing(base: Data(), local: local.workspace.drawing,
                                                remote: remote.workspace.drawing)
        result.modifiedAt = max(local.modifiedAt, remote.modifiedAt)
        return result
    }

    private static func pick<T: Equatable>(_ base: T, _ local: T, _ remote: T) -> T {
        local == base ? remote : local
    }

    /// Merges a list of identified items, keeping local order and adding the
    /// remote side's new items after it.
    static func mergeItems<T: Identifiable & Equatable>(_ base: [T], _ local: [T], _ remote: [T]) -> [T] {
        let baseByID = Dictionary(base.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let localByID = Dictionary(local.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let remoteByID = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })

        func resolved(_ id: T.ID) -> T? {
            let b = baseByID[id], l = localByID[id], r = remoteByID[id]
            switch (b, l, r) {
            case let (_, l?, nil):
                // Remote deleted it, or never had it. Keep it if local is new
                // or edited it; drop it if local left it untouched.
                guard let b else { return l }
                return l == b ? nil : l
            case let (b?, nil, r?):
                // Local deleted it: honour that unless remote edited it since.
                return r == b ? nil : r
            case let (nil, nil, r?):
                return r
            case let (b, l?, r?):
                if l == r { return l }
                if let b, l == b { return r }
                return l
            default:
                return nil
            }
        }

        var seen = Set<T.ID>()
        var result: [T] = []
        for item in local {
            seen.insert(item.id)
            if let kept = resolved(item.id) { result.append(kept) }
        }
        for item in remote where !seen.contains(item.id) {
            seen.insert(item.id)
            if let kept = resolved(item.id) { result.append(kept) }
        }
        // Items only base had were deleted on both sides.
        return result
    }

    /// Both sides' ink: local strokes plus strokes the remote side added.
    static func mergeDrawing(base: Data, local: Data, remote: Data) -> Data {
        if local == remote || remote == base { return local }
        if local == base { return remote }
        guard let localDrawing = try? PKDrawing(data: local),
              let remoteDrawing = try? PKDrawing(data: remote) else { return local }
        let baseDrawing = (try? PKDrawing(data: base)) ?? PKDrawing()
        let known = Set((baseDrawing.strokes + localDrawing.strokes).map(StrokeKey.init))
        let added = remoteDrawing.strokes.filter { !known.contains(StrokeKey($0)) }
        guard !added.isEmpty else { return local }
        return PKDrawing(strokes: localDrawing.strokes + added).dataRepresentation()
    }

    /// Strokes have no identity of their own; where they sit and how many
    /// points they have tells them apart well enough.
    private struct StrokeKey: Hashable {
        let x, y, w, h: Int
        let points: Int

        init(_ stroke: PKStroke) {
            let b = stroke.renderBounds
            x = Int((b.minX * 10).rounded()); y = Int((b.minY * 10).rounded())
            w = Int((b.width * 10).rounded()); h = Int((b.height * 10).rounded())
            points = stroke.path.count
        }
    }
}

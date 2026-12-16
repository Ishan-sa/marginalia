# Marginalia

A free, open-source reading workspace for iPad and Mac. Read a PDF on the left,
pull passages out onto a workspace on the right, and arrange them into an
argument. Every excerpt stays linked to the exact spot it came from.

Built for law school reading (cases, statutes, articles), but it works for any PDF.

## What it does

- **Projects**: one per class, case or assignment, holding any number of PDFs and one workspace.
- **Reader**: PDFKit reader with document tabs; keeps your place in each document.
- **Highlights**: select text, pick one of five colours. A list per document lets you jump to or delete them.
- **Excerpts**: select text and tap *Excerpt*. It becomes a card on the workspace, and the
  source text is underlined in blue so you can see what you've already pulled out.
- **Jump back**: tap an excerpt card and the reader scrolls to that passage and flashes it.
- **Workspace**: pan, pinch-zoom, *Fit*; drag cards; double-tap to add a note; long-press a card for colour, connect, delete.
- **Connect**: switch to Connect, tap two cards to draw a line between them (tap the pair again to remove it).
- **Ink**: switch to Ink to draw with Apple Pencil or a finger: three pens, a highlighter and an eraser.
- **Search**: ⌘F or the magnifying glass searches every document in the project at once.
- **Tutorial**: first launch offers a tutorial project with a short how-to and a fictional case to practise on.

Removing a document never deletes your thinking: its excerpt cards stay on the workspace as plain notes.

## Where your work is stored

Plain files in the app's Documents folder, visible in the Files app under
*On My iPad › Marginalia › Projects*:

```
Projects/<project-id>/project.json      ← highlights, cards, connections, ink
Projects/<project-id>/Documents/*.pdf   ← copies of your PDFs (originals untouched)
```

## Building

Requires Xcode 16 or newer (built and tested with Xcode 26.4) and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
brew install xcodegen
xcodegen generate
open Marginalia.xcodeproj
```

Pick an iPad simulator or *My Mac (Mac Catalyst)* and press Run.

Run the tests:

```bash
xcodebuild -project Marginalia.xcodeproj -scheme Marginalia \
  -destination 'platform=iOS Simulator,name=iPad Air 11-inch (M4)' test
```

### Installing on a real iPad

1. Plug the iPad into the Mac and trust the computer.
2. In Xcode, open the Marginalia target → *Signing & Capabilities*, tick
   *Automatically manage signing*, and choose your Apple ID as the Team.
3. Choose the iPad as the run destination and press Run.

With a free Apple ID the app stops opening after 7 days and needs to be run from
Xcode again; a paid Apple Developer account ($99/year) removes that limit and
allows TestFlight.

## Code map

| Path | What's there |
|---|---|
| `Marginalia/Model/Models.swift` | Project, documents, highlights, cards, links |
| `Marginalia/Model/TextAnchor+PDF.swift` | Turns a PDF selection into stable page/character ranges and back |
| `Marginalia/Model/ProjectStore.swift` | Loading and saving projects on disk |
| `Marginalia/Model/ProjectSession.swift` | Everything you can do inside an open project |
| `Marginalia/Model/SearchEngine.swift` | Cross-document search |
| `Marginalia/Views/` | SwiftUI screens; PDFKit and PencilKit wrappers |

## Not built yet

- Squeezing a document to see distant pages side by side (LiquidText's pinch-collapse)
- iCloud sync between iPad and Mac
- Importing Word/PowerPoint (convert to PDF first for now)
- Tapping underlined text in the reader to jump to its card
- Undo for workspace edits (ink has undo through PencilKit)
- Exporting the workspace as an outline or PDF

## License

MIT

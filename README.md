# Marginalia

A free, open-source reading workspace for iPad and Mac. Read a PDF on the left,
pull passages out onto a workspace on the right, and arrange them into an
argument. Every excerpt stays linked to the exact spot it came from.

Built for law school reading (cases, statutes, articles), but it works for any PDF.

![Marginalia on iPad: a case folded so the holding sits right above the disposition, with pages 3–4 pressed into the band between them, and linked excerpt cards on the workspace](docs/ipad.png)

## What it does

**Reading**
- **Projects**: one per class, case or assignment, holding any number of documents and one workspace.
- **Import almost anything**: PDF, Word, PowerPoint, Excel, Pages, plain text, Markdown, RTF, HTML and
  photos of handouts. Everything is converted to PDF on import so the features below work the same for all of it.
  Word and PowerPoint keep their layout on both iPad and Mac: fonts, colours, lists, tables, images, slides.
- **Text recognition**: photos and scanned PDFs are read on the device, and their words are laid
  invisibly over the page, so a scan can be highlighted, excerpted and searched like typed text.
- **Reader**: PDFKit reader with document tabs; keeps your place in each document.
- **Squeeze to fold**: pinch two fingers together vertically and the text between them presses flat,
  like closing an accordion. Let go and the document folds: the passage above stays in the top pane,
  the passage below opens in the bottom pane at the line under your finger, and a pleated band between
  them shows the hidden pages squashed, with their page numbers. Both panes scroll on their own and the
  band follows; tap it to unfold.
- **Split reader**: the split button opens a second pane with a strip of page thumbnails; tap one to
  send the lower pane there, or show a different document to compare two cases.
- **Highlights**: select text, pick one of five colours. A list per document lets you jump to or delete them.
- **Search**: ⌘F or the magnifying glass searches every document in the project at once.

**Thinking**
- **Excerpts**: select text and tap *Excerpt*. It becomes a card on the workspace, and the
  source text is underlined in blue so you can see what you've already pulled out.
- **Linked both ways**: tap an excerpt card and the reader jumps to the passage; tap underlined
  text in the reader and the workspace pans to its card.
- **Workspace**: pan, pinch-zoom, *Fit*; drag cards; double-tap to add a note; long-press a card for colour, connect, delete.
- **Connect**: switch to Connect, tap two cards to draw a line between them (tap the pair again to remove it).
- **Ink**: switch to Ink to draw with Apple Pencil or a finger: three pens, a highlighter and an eraser.
- **Undo / redo**: every workspace and highlight change (⌘Z, ⇧⌘Z). A burst of typing is one step.

**Getting work out**
- **Outline**: export the project as Markdown, with the workspace in reading order (connected cards grouped),
  every excerpt quoted and cited by document and page, then all highlights by document. Paste it into
  Word, Google Docs or Notes.
- **Workspace PDF**: export the workspace (cards, connections and ink) as a one-page vector PDF.
- **iCloud Drive sync** between iPad and Mac (opt-in, see below).
- **Tutorial**: first launch offers a tutorial project with a short how-to and a fictional case to practise on.

Removing a document never deletes your thinking: its excerpt cards stay on the workspace as plain notes.

## Where your work is stored

Plain files, visible in the Files app under *On My iPad › Marginalia › Projects*
(or *iCloud Drive › Marginalia* when syncing):

```
Projects/<project-id>/project.json      ← highlights, cards, connections, ink
Projects/<project-id>/Documents/*.pdf   ← PDF copies of your documents (originals untouched)
```

Highlights and underlines are drawn over the page, never written into the PDF.

## Building

Requires Xcode 16 or newer (built and tested with Xcode 26.4) and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
brew install xcodegen
xcodegen generate
open Marginalia.xcodeproj
```

Pick an iPad simulator or *My Mac (Mac Catalyst)* and press Run.

Run the tests (on the Mac build; also works on an iPad simulator):

```bash
xcodebuild -project Marginalia.xcodeproj -scheme Marginalia \
  -destination 'platform=macOS,variant=Mac Catalyst' \
  CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= test
```

### Installing on a real iPad

1. Plug the iPad into the Mac and trust the computer.
2. In Xcode, open the Marginalia target → *Signing & Capabilities*, tick
   *Automatically manage signing*, and choose your Apple ID as the Team.
3. Choose the iPad as the run destination and press Run.

With a free Apple ID the app stops opening after 7 days and needs to be run from
Xcode again; a paid Apple Developer account ($99/year) removes that limit and
allows TestFlight.

### Turning on iCloud sync

iCloud only works in apps signed by a **paid** Apple Developer account, and a free account can't
install an app that asks for it. So it's off by default.

1. In `project.yml`, set `MARGINALIA_ICLOUD: "YES"` and change the container
   `iCloud.com.ishansachdeva.marginalia` (here, in `Marginalia/Model/StorageSettings.swift` and in the
   `*-iCloud.entitlements` files) to one under your own bundle ID.
2. Run `xcodegen generate`, pick your paid team under *Signing & Capabilities*, and build.
3. On each device: Marginalia › ⋯ › Settings › *iCloud Drive*. Projects move into iCloud and stay in sync.

If both devices change a project before they sync, the edits are merged rather than one copy
overwriting the other: cards, highlights, links and documents are combined one by one, a card
deleted on one device but edited on the other is kept, and ink from both is combined. Only when both
devices changed the very same card does the device doing the merge win.

## Code map

| Path | What's there |
|---|---|
| `Marginalia/Model/Models.swift` | Project, documents, highlights, cards, links |
| `Marginalia/Model/TextAnchor+PDF.swift` | Turns a PDF selection into stable page/character ranges and back |
| `Marginalia/Model/ProjectStore.swift` | Loading and saving projects on disk |
| `Marginalia/Model/ProjectSession.swift` | Everything you can do inside an open project |
| `Marginalia/Model/SearchEngine.swift` | Cross-document search |
| `Marginalia/Model/DocumentConverter.swift` | Turns imports into PDF |
| `Marginalia/Model/WordHTMLConverter.swift` | Lays out .docx files from their XML (used on the Mac) |
| `Marginalia/Model/PowerPointRenderer.swift` | Draws .pptx slides from their XML (used on the Mac) |
| `Marginalia/Model/XMLTree.swift`, `ZipArchive.swift` | Reads Office files without dependencies |
| `Marginalia/Model/OfficeTextExtractor.swift` | Last-resort plain text from .docx/.pptx |
| `Marginalia/Model/TextRecognizer.swift` | Text recognition for photos and scans |
| `Marginalia/Model/ProjectMerge.swift` | Merges edits made on two devices |
| `Marginalia/Views/Squeeze.swift` | The squeeze gesture and the fold band |
| `Marginalia/Model/OutlineExporter.swift` | Markdown outline export |
| `Marginalia/Model/StorageSettings.swift` | Local vs iCloud Drive storage |
| `Marginalia/Views/` | SwiftUI screens; PDFKit and PencilKit wrappers |

## Known limits

- **Squeezing is a touch gesture**: on the Mac, use the split button instead. When you squeeze near
  the very top of a document there's nothing above to scroll into view, so the fold starts a little
  lower than your top finger.
- **Office files on the Mac**: Word and PowerPoint are laid out by Marginalia itself, which covers
  ordinary documents, briefs and lecture slides well but isn't pixel-identical to Office (charts,
  SmartArt, text effects and embedded fonts are simplified). Old `.doc`/`.ppt` and Excel/iWork files
  can only be imported on iPad.
- **Text recognition** is as good as the photo: handwriting and very skewed or blurry pages may come
  out with gaps.
- **iCloud sync** is tested with two simulated devices sharing a folder; live sync between two real
  devices needs a paid developer account to try.

## License

MIT

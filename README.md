# Marginalia

A free, open-source reading workspace for iPad and Mac. Read a document on the left, pull passages
out onto a workspace on the right, and arrange them into an argument. Every excerpt stays linked to
the exact spot it came from.

Built for law school reading (cases, statutes, articles), but it works for anything you read
closely.

![Marginalia on iPad: a case folded so the holding sits right above the disposition, with pages 3–4 pressed into the band between them](docs/ipad.png)

- [What it does](#what-it-does)
- [Install](#install)
- [Set it up with an AI agent](#set-it-up-with-an-ai-agent)
- [Where your work is stored](#where-your-work-is-stored)
- [Building from source](#building-from-source)
- [Known limits](#known-limits)

## What it does

**Reading**

- **Projects**: one per class, case or assignment, each holding any number of documents and one
  workspace.
- **Import almost anything**: PDF, Word, PowerPoint, Excel, Pages, plain text, Markdown, RTF, HTML
  and photos of handouts. Everything becomes a PDF on import, so the features below work the same
  for all of it. Word and PowerPoint keep their layout on both iPad and Mac: fonts, colours, lists,
  tables, images and slides.
- **Text recognition**: photos and scanned PDFs are read on the device, and their words are laid
  invisibly over the page, so a scan can be highlighted, excerpted and searched like typed text.
- **Reader** with document tabs that keeps your place in each document.
- **Squeeze to fold**: pinch two fingers together vertically and the text between them presses
  flat, like closing an accordion. Let go and the document folds: the passage above stays in the
  top pane, the passage below opens in the bottom pane at the line under your finger, and a pleated
  band between them shows the hidden pages, squashed, with their page numbers. Both panes scroll on
  their own and the band follows. Tap it to unfold.
- **Split reader**: the split button opens a second pane with a strip of page thumbnails. Tap one
  to send the lower pane there, or show a different document to compare two cases.
- **Highlights** in five colours, with a list per document to jump to or delete them.
- **Search** every document in the project at once (⌘F or the magnifying glass).

**Thinking**

- **Excerpts**: select text and tap *Excerpt*. It becomes a card on the workspace, and the source
  text is underlined so you can see what you've already pulled out.
- **Linked both ways**: tap an excerpt card and the reader jumps to the passage; tap underlined text
  in the reader and the workspace pans to its card.
- **Workspace**: pan, pinch to zoom and *Fit*; drag cards around; double-tap to add a note;
  long-press a card to recolour, connect or delete it.
- **Connect**: switch to Connect and tap two cards to draw a line between them. Tap the pair again
  to remove it.
- **Ink**: switch to Ink to write or draw with Apple Pencil or a finger: three pens, a highlighter
  and an eraser.
- **Undo and redo** for every workspace and highlight change (⌘Z, ⇧⌘Z). A burst of typing is one
  step.

**Getting work out**

- **Outline**: export the project as Markdown, with the workspace in reading order (connected cards
  grouped), every excerpt quoted and cited by document and page, then all highlights by document.
  Paste it into Word, Google Docs or Notes.
- **Workspace PDF**: export the workspace (cards, connections and ink) as a one-page vector PDF.
- **iCloud Drive sync** between iPad and Mac (optional, needs a paid Apple Developer account).
  Edits made on both devices before they sync are merged item by item.
- **Tutorial**: the first launch offers a tutorial project with a short how-to and a fictional case
  to practise on.

Removing a document never deletes your thinking: its excerpt cards stay on the workspace as plain
notes.

![Marginalia on a Mac: the tutorial document beside the workspace](docs/mac.png)

## Install

Marginalia isn't on the App Store.

| Device | How | Needs |
|---|---|---|
| **Mac** | Download the disk image from the [latest release](https://github.com/Ishan-sa/marginalia/releases/latest), drag the app to Applications, and allow it once in *System Settings › Privacy & Security* | macOS 14 or later |
| **iPad** | Build and install from a Mac with `scripts/marginalia ipad` | A Mac with Xcode, an Apple ID and a cable |

On an iPad, a free Apple ID can install the app for **7 days at a time**. Reinstalling keeps all
your projects, and `scripts/marginalia auto-refresh on` has your Mac renew it in the background. A
paid Apple Developer account makes each install last a year.

Step-by-step instructions for both are in [docs/INSTALL.md](docs/INSTALL.md).

## Set it up with an AI agent

Open this repository with an AI coding agent (Claude Code, Codex, Cursor or similar) and ask it to
**set up Marginalia**. [AGENTS.md](AGENTS.md) tells it what to do. It asks which devices you want
(Mac, iPad or both) and what kind of Apple ID you have, installs what's missing, builds and installs
the app, and turns on automatic renewal for the iPad. It never asks for your passwords: you type
those into Xcode or macOS yourself.

## Where your work is stored

Everything stays on your devices as plain files. Marginalia has no accounts, no servers and no
analytics, and text recognition runs on the device.

| Where | Folder |
|---|---|
| iPad | *Files › On My iPad › Marginalia › Projects* |
| Mac | `~/Library/Containers/com.ishansachdeva.marginalia/Data/Documents/Projects` |
| iCloud (if turned on) | *iCloud Drive › Marginalia › Projects* |

```
Projects/<project-id>/project.json      highlights, cards, connections, ink
Projects/<project-id>/Documents/*.pdf   PDF copies of your documents (originals untouched)
```

Highlights and underlines are drawn over the page, never written into the PDF. On the iPad,
deleting the app deletes its projects too, so copy them somewhere first if you ever remove it.

## Building from source

Requires a Mac with [Xcode](https://apps.apple.com/app/xcode/id497799835) 16 or later (developed
with Xcode 26). To install on an iPad, Xcode must be at least as new as the iPad's iPadOS. The Xcode
project is generated by [XcodeGen](https://github.com/yonaskolb/XcodeGen), which the script fetches
by itself if it isn't installed.

`scripts/marginalia` does the common jobs and explains any failure:

| Command | What it does |
|---|---|
| `scripts/marginalia doctor` | Checks Xcode, XcodeGen, your Apple ID and connected iPads, and says what's missing |
| `scripts/marginalia mac --install` | Builds the Mac app (Apple silicon and Intel) and copies it to Applications |
| `scripts/marginalia dmg` | Builds `dist/Marginalia-<version>.dmg` to share |
| `scripts/marginalia ipad` | Builds and installs on a connected iPad, signed with your Apple ID |
| `scripts/marginalia refresh` | Renews the iPad install when fewer than 2 days of its signature are left |
| `scripts/marginalia auto-refresh on` | Runs `refresh` in the background every 6 hours (also `off`, `status`) |
| `scripts/marginalia ipa` | Builds an unsigned `.ipa` for sideloading tools that sign apps themselves |
| `scripts/marginalia test` | Runs the test suite |
| `scripts/marginalia xcode` | Generates the Xcode project and opens it |

In Xcode, pick an iPad simulator or *My Mac (Mac Catalyst)* and press Run. The project is generated
from `project.yml`, so change that rather than the project.

### Turning on iCloud sync

iCloud only works in apps signed by a paid Apple Developer account, and a free account can't
install an app that asks for it, so it's off by default.

1. Replace the container `iCloud.com.ishansachdeva.marginalia` with one under your own team, in
   `project.yml`, `Marginalia/Model/StorageSettings.swift` and both `*-iCloud.entitlements` files.
2. In `project.yml`, set `MARGINALIA_ICLOUD: "YES"`.
3. Run `scripts/marginalia xcode`, choose your team under *Signing & Capabilities*, and build for
   each device.
4. On each device: *⋯ › Settings › iCloud Drive*. Projects move into iCloud and stay in sync.

When both devices change a project before they sync, the edits are merged: cards, highlights, links
and documents are combined one by one, a card deleted on one device but edited on the other is
kept, and ink from both is combined. Only when both changed the very same card does the device
doing the merge win.

### Code map

| Path | What's there |
|---|---|
| `Marginalia/Model/Models.swift` | Projects, documents, highlights, cards, links |
| `Marginalia/Model/ProjectSession.swift` | Everything you can do inside an open project, with undo |
| `Marginalia/Model/ProjectStore.swift` | Loading and saving projects; picking up changes from other devices |
| `Marginalia/Model/ProjectMerge.swift` | Merges edits made on two devices |
| `Marginalia/Model/TextAnchor+PDF.swift` | Turns a PDF selection into stable page and character ranges, and back |
| `Marginalia/Model/SearchEngine.swift` | Search across documents |
| `Marginalia/Model/DocumentConverter.swift` | Turns imports into PDF |
| `Marginalia/Model/WordHTMLConverter.swift` | Lays out `.docx` files from their XML (used on the Mac) |
| `Marginalia/Model/PowerPointRenderer.swift` | Draws `.pptx` slides from their XML (used on the Mac) |
| `Marginalia/Model/XMLTree.swift`, `ZipArchive.swift` | Read Office files without dependencies |
| `Marginalia/Model/OfficeTextExtractor.swift` | Last-resort plain text from `.docx` and `.pptx` |
| `Marginalia/Model/TextRecognizer.swift` | Text recognition for photos and scans |
| `Marginalia/Model/OutlineExporter.swift` | Markdown outline export |
| `Marginalia/Model/StorageSettings.swift` | Local or iCloud Drive storage |
| `Marginalia/Views/Squeeze.swift` | The squeeze gesture and the fold band |
| `Marginalia/Views/` | SwiftUI screens; PDFKit and PencilKit wrappers |
| `MarginaliaTests/` | Unit tests and sample files |
| `scripts/marginalia` | Build and install tool |

## Known limits

- **iPad installs from a free Apple ID last 7 days.** That's Apple's rule for apps not from the App
  Store. Reinstalling keeps everything, and `auto-refresh` does it for you.
- **Squeezing is a touch gesture.** On the Mac, use the split button instead. Squeezing near the very
  top of a document folds a little below your top finger, since there's nothing above to scroll to.
- **Office files on the Mac** are laid out by Marginalia itself. That handles ordinary documents,
  briefs and lecture slides well, but it isn't pixel-identical to Office: charts, SmartArt, text
  effects and embedded fonts are simplified. Old `.doc` and `.ppt` files, Excel and iWork files can
  only be imported on an iPad.
- **Text recognition** is only as good as the photo. Handwriting and very skewed or blurry pages may
  come out with gaps.
- **iCloud sync** is tested with two simulated devices sharing a folder, not yet between two real
  devices.

## Contributing

Issues and pull requests are welcome. [AGENTS.md](AGENTS.md#working-on-the-code) explains how the
code is laid out and the conventions it follows (it's written for AI agents, but it works just as
well for people). Run `scripts/marginalia test` before sending a change.

## License

[MIT](LICENSE)

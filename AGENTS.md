# AGENTS.md

Instructions for AI coding agents (Claude Code, Codex, Cursor, Copilot, Gemini and others) working
in this repository. There are two jobs you may be asked to do:

1. **Set up Marginalia for the person you're helping**: get the app onto their Mac, their iPad or
   both. Most people who hand you this repository want this. Start at
   [Setting up Marginalia](#setting-up-marginalia).
2. **Work on the code.** See [Working on the code](#working-on-the-code).

If the request is vague ("set this up", "install this", "help me use this"), it's job 1.

---

## Setting up Marginalia

Marginalia is a free reading app for iPad and Mac: PDFs on one side, a workspace for excerpts and
notes on the other. The person you're helping may not be technical. Your job is to get it running
for them with as little effort on their part as possible, while explaining what you're doing in
plain words.

### Rules

- **Ask one question at a time**, in plain language, and say which answer you recommend and why.
  Skip any question the person has already answered.
- **Never ask for, read or type a password**: not their Apple ID, not their Mac password. When
  something needs one, tell them where it will appear (Xcode's Accounts window, a Terminal prompt,
  a System Settings dialog) and let them type it themselves. For a command that needs `sudo`, give
  them the command to paste into Terminal.
- **Use `scripts/marginalia`** for every build and install step. It checks what it needs, explains
  every failure, and remembers choices in `.marginalia-local`. Don't hand-roll `xcodebuild`
  commands unless the script can't do the job.
- **Protect their work.** Their projects live inside the app. Never delete the app from the iPad,
  never remove `~/Library/Containers/com.ishansachdeva.marginalia` on the Mac, and never change
  the bundle ID after the first install: any of these loses their highlights, cards and notes.
  Reinstalling over an existing copy is always safe.
- **Say how long things take** before you start them. Installing Xcode is a multi-gigabyte
  download that can take an hour.
- **Don't commit** `build/`, `dist/` or `.marginalia-local`, and don't push anything to the
  repository on their behalf.

### Step 1: Ask what they want

Ask these in order and stop when you have what you need.

1. **"Which devices should Marginalia be on: this Mac, an iPad, or both?"**

2. *Mac only:* **"I can install a ready-made copy (about 2 MB, nothing else to install), or build
   it from the source code, which needs Apple's Xcode (several GB). Which would you like?"**
   Recommend the ready-made copy unless they want to change the code. → [Path A](#path-a-mac-from-the-ready-made-disk-image)
   or [Path B](#path-b-mac-built-from-source).

3. *iPad (alone or with the Mac):* **"Do you have a paid Apple Developer account, or just a normal
   Apple ID?"** Explain the difference before they answer:
   - A **normal (free) Apple ID** works. Apple only lets apps installed this way run for **7 days**
     at a time; after that the app won't open until it's reinstalled. Reinstalling keeps everything
     in it, and this Mac can do it automatically in the background (next question).
   - A **paid account** ($99/year) makes an install last a year and unlocks iCloud sync between
     iPad and Mac.

   An iPad always needs a Mac with Xcode to install from; there's no download that installs
   directly on an iPad. → [Path C](#path-c-ipad)

4. *iPad with a free Apple ID:* **"Shall I set this Mac to renew the iPad app automatically? It
   checks quietly every few hours and reinstalls when the 7 days are nearly up. The iPad just needs
   to be on the same Wi-Fi as this Mac now and then."** Recommend yes.

5. *Both devices with a paid account:* **"Would you like your projects to sync between iPad and Mac
   through iCloud?"** → [iCloud sync](#optional-icloud-sync-paid-account-only).

Then tell them the plan in two or three sentences ("I'll check your Mac, install Xcode if it's
missing, then…") and begin.

### Step 2: Check the Mac

```bash
scripts/marginalia doctor
```

It reports macOS, Xcode, XcodeGen, Apple IDs signed into Xcode and connected iPads, and says how to
fix each missing piece. Requirements:

| Needed for | What |
|---|---|
| Everything | A Mac on macOS 14 (Sonoma) or later |
| Building (Paths B and C) | **Xcode 16 or later** from the Mac App Store, opened once. Developed with Xcode 26. |
| Building | **XcodeGen** (`brew install xcodegen`). Without Homebrew, either install Homebrew from https://brew.sh (it asks for their Mac password in Terminal) or use a release from https://github.com/yonaskolb/XcodeGen/releases |
| iPad | Xcode's iOS platform (`xcodebuild -downloadPlatform iOS`, several GB) |

To start the Xcode download, open its App Store page and ask them to click **Get**:

```bash
open "macappstores://apps.apple.com/app/xcode/id497799835"
```

When it finishes, have them open Xcode once and accept anything it asks. If a build later complains
about components or a license, give them `sudo xcodebuild -runFirstLaunch` to paste into Terminal.

### Path A: Mac, from the ready-made disk image

1. Get the disk image. If this repository has GitHub releases, download the latest
   `Marginalia-<version>.dmg` (with the `gh` tool: `gh release download --pattern '*.dmg'`). Or, if
   Xcode and XcodeGen are already installed, build one with `scripts/marginalia dmg` (it lands in
   `dist/`). If you build it on this Mac, use Path B instead: it installs directly and skips step 3.
2. Open the disk image and copy the app to Applications:
   ```bash
   hdiutil attach -nobrowse dist/Marginalia-*.dmg     # or the downloaded file
   ditto "/Volumes/Marginalia <version>/Marginalia.app" /Applications/Marginalia.app
   hdiutil detach "/Volumes/Marginalia <version>"
   ```
3. The app isn't signed by a registered Apple developer, so macOS blocks a *downloaded* copy the
   first time. Either clear the download flag (with their go-ahead):
   ```bash
   xattr -dr com.apple.quarantine /Applications/Marginalia.app
   ```
   or walk them through it: open the app, click **Done**, then **System Settings › Privacy &
   Security › Open Anyway**, and enter their Mac password. Either way it's needed only once.
4. Open it (`open -a Marginalia`) and confirm it shows the Marginalia window.

### Path B: Mac, built from source

```bash
scripts/marginalia mac --install
open -a Marginalia
```

Builds for Apple silicon and Intel and copies the app to `/Applications` (or `~/Applications`). A
copy built on the same Mac opens without any security prompt. To update later: `git pull`, then
run the same command; their projects are kept.

### Path C: iPad

Do these in order. Steps 1–4 happen once.

1. **Sign in to Xcode.** Ask them to open **Xcode › Settings › Accounts**, click **+**, choose
   **Apple ID** and sign in (a free Apple ID is fine). They type the password; you never do.
   Check with `scripts/marginalia teams`: the account's team should be listed (a free account's
   team is usually called "Personal Team").
2. **Connect the iPad** with a cable. On the iPad: unlock it and tap **Trust**, then enter the
   iPad passcode. Check with `scripts/marginalia devices`.
3. **Install**:
   ```bash
   scripts/marginalia ipad
   ```
   The first run registers the iPad with their Apple ID and can take a few minutes. If it reports
   that **Developer Mode** is off: on the iPad, **Settings › Privacy & Security › Developer Mode**,
   switch it on, restart when asked, confirm with **Turn On**, then run the command again. (The
   switch only appears after Xcode has talked to the iPad once, so the first attempt may be what
   makes it appear.)
4. **Trust the developer** on the iPad, once: **Settings › General › VPN & Device Management ›**
   their Apple ID **› Trust**. The script says when this is needed. After that, Marginalia opens
   like any app.
5. *Free Apple ID only:* **keep it renewed.** If they said yes to automatic renewal:
   ```bash
   scripts/marginalia auto-refresh on
   scripts/marginalia auto-refresh status
   ```
   This installs a small background job (a LaunchAgent) that runs `scripts/marginalia refresh`
   every 6 hours. Refresh reinstalls only once the install is 5 days old, over Wi-Fi or cable,
   keeping all projects. It needs the Mac awake and the iPad on the same Wi-Fi at some point in
   those two spare days. Before relying on it, test that the Mac can reach the iPad without a
   cable: unplug it, keep both on the same Wi-Fi, and run `scripts/marginalia refresh --force`. If
   the iPad isn't found, open Xcode's **Window › Devices and Simulators** with the cable connected,
   select the iPad, and make sure **Connect via network** is ticked (on recent Xcode versions it's
   automatic once paired).

   If they'd rather not run a background job, tell them to ask you (or run
   `scripts/marginalia refresh`) once a week.

Free Apple IDs can have at most 3 apps installed this way at once. If the build says the limit is
reached, they'll need to remove a different sideloaded app (never Marginalia, or its projects go).

### Optional: iCloud sync (paid account only)

Free Apple IDs can't sign apps that use iCloud, so it's off by default. With a paid account:

1. Pick a container ID under their own team, e.g. `iCloud.com.theirname.marginalia`, and replace
   `iCloud.com.ishansachdeva.marginalia` with it in `project.yml`,
   `Marginalia/Model/StorageSettings.swift`, `Marginalia/Marginalia-iCloud.entitlements` and
   `Marginalia/Marginalia-Mac-iCloud.entitlements`.
2. In `project.yml`, set `MARGINALIA_ICLOUD: "YES"`.
3. For the Mac, open the project in Xcode (`xcodegen generate && open Marginalia.xcodeproj`),
   choose their team under *Signing & Capabilities*, and run it once on *My Mac*, so the Mac build
   is signed with iCloud too. (`scripts/marginalia mac` signs locally, without a team, which
   can't carry iCloud.)
4. Reinstall the iPad with `scripts/marginalia ipad`.
5. In the app on each device: **⋯ › Settings › iCloud Drive**. Projects move into iCloud and stay in
   sync; edits made on both devices at once are merged.

### Moving work between devices without iCloud

Projects are plain folders. On the iPad they're in **Files › On My iPad › Marginalia › Projects**;
each project folder can be AirDropped or copied to the other device's Marginalia folder. On the Mac
the folder is `~/Library/Containers/com.ishansachdeva.marginalia/Data/Documents/Projects`. The
app picks up copied projects the next time it opens.

### When you're done

Tell them, briefly: what's installed and where, how to open it, whether the iPad renews itself,
and how to update later ("ask me to update Marginalia": `git pull`, then the same install
commands). Offer to open the tutorial project (on first launch the app offers one).

### Troubleshooting

| Symptom | Fix |
|---|---|
| `Signing for "Marginalia" requires a development team` | No Apple ID in Xcode: Path C step 1. |
| `No profiles for … were found` / device not registered | Run `scripts/marginalia ipad` again with the iPad connected by cable and unlocked. |
| `Developer Mode disabled` | Path C step 3. |
| iPad says **Untrusted Developer** | Path C step 4. |
| Free-account app limit reached | Remove another sideloaded app (not Marginalia). |
| Xcode account "session expired" or asks to sign in | Have them sign in again in Xcode › Settings › Accounts. Background renewal can't work until they do. |
| iPad app stopped opening after a week | The 7-day signature ran out. `scripts/marginalia refresh --force` with the iPad connected; projects are intact. |
| Mac: "Marginalia can't be opened" / "Not Opened" | Path A step 3. |
| Build fails with an unfamiliar error | The full log is in `build/logs/`. Read it before retrying. |

---

## Working on the code

- **Stack:** SwiftUI and UIKit, one iPad app that also runs on the Mac through Mac Catalyst. PDFKit
  for reading, PencilKit for ink, Vision for text recognition. No third-party dependencies.
- **Project file:** generated from `project.yml` by XcodeGen. `Marginalia.xcodeproj` and
  `Marginalia/Info.plist` are generated and ignored by git; change `project.yml`, not the project.
- **Build and test:** `scripts/marginalia test` (runs on the Mac build, which is faster and more
  reliable than the simulator). For the simulator, regenerate with `xcodegen generate` and build the
  `Marginalia` scheme for an iPad simulator.
- **Map:** the README's *Code map* section lists what lives where. Start with
  `Model/ProjectSession.swift` (everything you can do in an open project) and
  `Model/ProjectStore.swift` (files on disk, sync).
- **Conventions:**
  - Swift 5 language mode; UI and model types are `@MainActor`.
  - Project data is plain JSON (`Model/Models.swift`). Keep new fields optional or defaulted so
    older files still load.
  - Never write marks into users' PDFs; highlights and underlines are drawn over the page.
  - Add or update a test in `MarginaliaTests` with each behaviour change.
  - Small, focused commits with messages that say what changed and why.
  - Don't copy names, artwork or code from proprietary apps.

# AGENTS.md

Instructions for AI coding agents (Claude Code, Codex, Cursor, Copilot, Gemini and others) working
in this repository. There are two jobs you may be asked to do:

1. **Set up Marginalia for the person you're helping**: get the app onto their Mac, their iPad or
   both. Most people who hand you this repository want this. Start at
   [Setting up Marginalia](#setting-up-marginalia).
2. **Work on the code.** See [Working on the code](#working-on-the-code).

If the request is vague ("set this up", "install this", "help me use this"), it's job 1. If
Marginalia is already installed and they want the newest version, go to [Updating](#updating).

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
  never remove `~/Library/Containers/com.ishansachdeva.marginalia` on the Mac, and never delete
  `.marginalia-local` or change the bundle ID after the first iPad install: any of these can cost
  them their highlights, cards and notes. Reinstalling over an existing copy is always safe.
- **Say how long things take** before you start them. Installing Xcode is a multi-gigabyte
  download that can take an hour or more.
- **Don't commit** `build/`, `dist/` or `.marginalia-local`, and don't push anything to the
  repository on their behalf.

### Step 1: Ask what they want

Ask these in order and stop when you have what you need.

1. **"Which devices should Marginalia be on: this Mac, an iPad, or both?"**

2. *Mac only:* **"I can install a ready-made copy (about 2 MB, nothing else to install), or build
   it from the source code, which needs Apple's Xcode (several GB). Which would you like?"**
   Recommend the ready-made copy unless they want to change the code.
   → [Path A](#path-a-mac-from-the-ready-made-disk-image) or [Path B](#path-b-mac-built-from-source).

   *Both devices:* the iPad needs Xcode anyway, so build the Mac app too.
   → [Path B](#path-b-mac-built-from-source), then [Path C](#path-c-ipad).

3. *iPad (alone or with the Mac):* **"Do you have a paid Apple Developer account, or just a normal
   Apple ID?"** Explain the difference before they answer:
   - A **normal (free) Apple ID** works. Apple only lets apps installed this way run for **7 days**
     at a time; after that the app won't open until it's reinstalled. Reinstalling keeps everything
     in it, and this Mac can do it automatically in the background (next question).
   - A **paid account** ($99/year) makes an install last a year and unlocks iCloud sync between
     iPad and Mac.

   An iPad always needs a Mac with Xcode to install from; there's no download that installs
   directly on an iPad.

4. *iPad with a free Apple ID:* **"Shall I set this Mac to renew the iPad app automatically? It
   checks quietly every few hours and reinstalls when the 7 days are nearly up. The iPad just needs
   to be on the same Wi-Fi as this Mac now and then."** Recommend yes.

5. *Both devices with a paid account:* **"Would you like your projects to sync between iPad and Mac
   through iCloud?"** → [iCloud sync](#optional-icloud-sync-paid-account-only).

Then tell them the plan in two or three sentences ("I'll check your Mac, install Xcode if it's
missing, then…") and begin.

### Step 2: Check the Mac (Paths B and C)

Path A needs nothing installed; skip this step for it.

```bash
scripts/marginalia doctor
```

It reports macOS, Xcode, the iOS platform, Apple IDs signed into Xcode and paired iPads (with their
iPadOS version), and says how to fix each missing piece. It exits with an error until the Mac can
build. Requirements:

| Needed for | What |
|---|---|
| Everything | A Mac on macOS 14 (Sonoma) or later |
| Building (Paths B and C) | **Xcode** from the Mac App Store, opened once. Xcode 16 or later builds the app; developed with Xcode 26. |
| iPad (Path C) | An Xcode **at least as new as the iPad's iPadOS** (iPadOS 26 needs Xcode 26, which needs macOS 15.6 or later). `doctor` compares them. Plus Xcode's iOS platform: `xcodebuild -downloadPlatform iOS` |
| Disk space | About 40 GB free for Xcode and the iOS platform |

XcodeGen, which generates the Xcode project, is fetched automatically on the first build (a pinned,
checksum-verified release). An installed copy (`brew install xcodegen`) is used if present.

To start the Xcode download, open its App Store page and ask them to click **Get**:

```bash
open "macappstores://apps.apple.com/app/xcode/id497799835"
```

When it finishes, have them open Xcode once and accept anything it asks. If a build later complains
about components or a license, give them `sudo xcodebuild -runFirstLaunch` to paste into Terminal.
The script finds Xcode in Applications even if the command-line tools are what's selected.

**Where the repository lives matters for the iPad.** If they want automatic renewal, the repository
must not be inside Desktop, Documents, Downloads or iCloud Drive: macOS doesn't let background
jobs read those folders. If it is, move it before building, for example
`mv <repository> ~/marginalia`, and continue from there.

### Path A: Mac, from the ready-made disk image

1. Find the disk image. First look for one they already have:
   `ls ~/Downloads/Marginalia-*.dmg`. Otherwise download the latest `Marginalia-<version>.dmg`
   from this repository's GitHub releases page (with the `gh` tool, if it's installed and signed
   in: `gh release download --pattern '*.dmg' --dir ~/Downloads`).
2. Copy the app to Applications:
   ```bash
   hdiutil attach -nobrowse -mountpoint /tmp/marginalia-dmg ~/Downloads/Marginalia-*.dmg
   ditto /tmp/marginalia-dmg/Marginalia.app /Applications/Marginalia.app
   hdiutil detach /tmp/marginalia-dmg
   ```
3. The app isn't signed by a registered Apple developer, so macOS blocks a *downloaded* copy the
   first time. Either clear the download flag (with their go-ahead):
   ```bash
   xattr -dr com.apple.quarantine /Applications/Marginalia.app
   ```
   or walk them through it: open the app, click **Done**, then **System Settings › Privacy &
   Security › Open Anyway**, and enter their Mac password. Either way it's needed only once.
4. Open it (`open -a Marginalia`) and confirm the Marginalia window appears.

To update later, see [Updating](#updating).

### Path B: Mac, built from source

```bash
scripts/marginalia mac --install
open -a Marginalia
```

This builds for Apple silicon and Intel and copies the app to `/Applications` (or
`~/Applications`). A copy built on the same Mac opens without any security prompt. To update
later, see [Updating](#updating).

### Path C: iPad

Do these in order. Steps 1–4 happen once.

1. **Sign in to Xcode.** Ask them to open **Xcode › Settings › Accounts**, click **+**, choose
   **Apple ID** and sign in (a free Apple ID is fine). They type the password; you never do.
   Check with `scripts/marginalia teams`: the account's team should be listed (a free account's
   team is usually called "Personal Team").
2. **Connect the iPad** with a cable. On the iPad: unlock it, tap **Trust** and enter the iPad
   passcode. Check with `scripts/marginalia devices`.
3. **Install**:
   ```bash
   scripts/marginalia ipad
   ```
   The first run registers the iPad with their Apple ID and can take several minutes. It prints how
   long the signature lasts.

   If it reports that **Developer Mode** is off: on the iPad, open **Settings › Privacy & Security
   › Developer Mode**, switch it on, restart when asked and confirm with **Turn On**, then run the
   command again. If the switch isn't there, open Xcode's **Window › Devices and Simulators** with
   the iPad plugged in, select it and wait until it finishes preparing; the switch appears after
   that.
4. **Trust the developer** on the iPad, once: **Settings › General › VPN & Device Management ›**
   their Apple ID **› Trust**. The script says when this is needed. After that, Marginalia opens
   like any app.
5. *Free Apple ID only:* **keep it renewed.** First check that the Mac can reach the iPad without
   the cable: unplug it, keep both on the same Wi-Fi with the iPad unlocked, and run
   ```bash
   scripts/marginalia refresh --force
   ```
   It should reinstall and print a *signed until* date about 7 days away. If the iPad isn't found,
   plug the cable back in, open Xcode's **Window › Devices and Simulators**, select the iPad and
   make sure **Connect via network** is ticked (on recent Xcode versions it's automatic once
   paired), then try again.

   Then, if they said yes to automatic renewal:
   ```bash
   scripts/marginalia auto-refresh on
   scripts/marginalia auto-refresh status
   ```
   This installs a small background job (a LaunchAgent) that runs `scripts/marginalia refresh`
   every 6 hours. Refresh does nothing until fewer than 2 days of the signature are left, then
   reinstalls with a fresh 7-day signature, keeping all projects. So the iPad needs to be on the
   same Wi-Fi as the Mac (or plugged in), with the Mac awake, at some point during those last 2
   days. If Marginalia happens to be open on the iPad at that moment it closes; everything is
   already saved.

   If they'd rather not run a background job, tell them to ask you (or run
   `scripts/marginalia refresh`) every 5 days or so.

Free Apple IDs can have at most 3 apps installed this way at once. If the build says the limit is
reached, they'll need to remove a different sideloaded app (never Marginalia, or its projects go).

### Optional: iCloud sync (paid account only)

Free Apple IDs can't sign apps that use iCloud, so it's off by default. With a paid account:

1. Pick a container ID under their own team, e.g. `iCloud.com.theirname.marginalia`, and replace
   `iCloud.com.ishansachdeva.marginalia` with it in `project.yml`,
   `Marginalia/Model/StorageSettings.swift`, `Marginalia/Marginalia-iCloud.entitlements` and
   `Marginalia/Marginalia-Mac-iCloud.entitlements`.
2. In `project.yml`, set `MARGINALIA_ICLOUD: "YES"`.
3. Reinstall the iPad with `scripts/marginalia ipad`.
4. The Mac app must be signed with their team to carry iCloud, which `scripts/marginalia mac`
   (signed locally, without a team) can't do. Run `scripts/marginalia xcode` to open the project,
   choose their team under *Signing & Capabilities*, pick *My Mac* and use **Product › Archive**,
   then in the Organizer **Distribute App › Copy App** and move the exported app into
   Applications.
5. In the app on each device: **⋯ › Settings › iCloud Drive**. Projects move into iCloud and stay
   in sync; edits made on both devices at once are merged.

### Moving work between devices without iCloud

Projects are plain folders. On the iPad they're in **Files › On My iPad › Marginalia › Projects**;
each project folder can be AirDropped or copied to the other device's Marginalia folder. On the Mac
the folder is `~/Library/Containers/com.ishansachdeva.marginalia/Data/Documents/Projects`. The
app picks up copied projects the next time it opens.

### Updating

Use this section when they ask to update Marginalia or get the latest version. Updating never
touches their projects, whichever way the app was installed. Don't delete the app's data folder
or the iPad app to "start clean".

1. **Get the latest code and instructions.** In this repository, run `git pull`, then reread this
   section in case it changed. Do this whichever way the app was installed. If `git pull` stops
   because files here were changed, show them what changed (`git status`) and ask before stashing
   or discarding anything.

2. **Compare the installed version with the newest release.**
   ```bash
   defaults read /Applications/Marginalia.app/Contents/Info.plist CFBundleShortVersionString
   curl -fsSL https://api.github.com/repos/Ishan-sa/marginalia/releases/latest | grep '"tag_name"'
   ```
   (The app may be in `~/Applications` instead.) The release tag has a leading `v`. If the
   versions match, the Mac is up to date; tell them so and stop, unless they also want the iPad
   updated.

3. **Work out how the Mac app was installed.** If this repository has a `build/mac` folder, it was
   built from source (Path B). If it doesn't, it came from the disk image (Path A). If you can't
   tell, ask: "Did we download Marginalia, or build it on this Mac with Xcode?" Both methods
   install the same app and keep projects, so a wrong guess costs only time. Don't move someone
   from the disk image to building from source (that means installing Xcode) just to update.

4. **Mac, from the disk image.** Download the newest disk image; an older `Marginalia-*.dmg`
   already in Downloads is out of date, so don't reuse it. Quit the app, then replace it.
   Removing the old app doesn't affect their projects, which live in
   `~/Library/Containers/com.ishansachdeva.marginalia`.
   ```bash
   url=$(curl -fsSL https://api.github.com/repos/Ishan-sa/marginalia/releases/latest | grep -o 'https://[^"]*\.dmg' | head -1)
   curl -fL -o ~/Downloads/"${url##*/}" "$url"
   osascript -e 'quit app "Marginalia"'
   hdiutil attach -nobrowse -mountpoint /tmp/marginalia-dmg ~/Downloads/"${url##*/}"
   rm -rf /Applications/Marginalia.app
   ditto /tmp/marginalia-dmg/Marginalia.app /Applications/Marginalia.app
   hdiutil detach /tmp/marginalia-dmg
   ```
   Then `open -a Marginalia`. A copy downloaded with `curl` normally opens without a security
   prompt. If macOS blocks it anyway, handle it as in
   [Path A](#path-a-mac-from-the-ready-made-disk-image) step 3.

5. **Mac, built from source.** Rebuild from the code you just pulled:
   ```bash
   osascript -e 'quit app "Marginalia"'
   scripts/marginalia mac --install
   open -a Marginalia
   ```

6. **iPad.** With the iPad unlocked and either plugged in or on the same Wi-Fi:
   ```bash
   scripts/marginalia ipad
   ```
   This also restarts the 7-day signature. With automatic renewal on, the pulled code would reach
   the iPad anyway at the next renewal, within a week; this command updates it now.

7. **Tell them** which version they have now and what changed, in a sentence or two from the
   release notes on the repository's GitHub releases page.

### When you're done

Tell them, briefly: what's installed and where, how to open it, whether the iPad renews itself and
until when it's signed, and that to update later they can just ask you to "update Marginalia".
Offer to open the tutorial project (on first launch the app offers one).

### Troubleshooting

| Symptom | Fix |
|---|---|
| `Signing for "Marginalia" requires a development team` | No Apple ID in Xcode: Path C step 1. |
| `No profiles for … were found` / device not registered | Run `scripts/marginalia ipad` again with the iPad connected by cable and unlocked. |
| Developer Mode is off, or its switch is missing | Path C step 3. |
| iPad says **Untrusted Developer** | Path C step 4. |
| Xcode is older than the iPad's iPadOS | Update Xcode from the App Store (it may need a newer macOS first). |
| `Unable to find a destination` / iPad not found over Wi-Fi | Unlock the iPad, put it on the same Wi-Fi, or plug it in. Then Path C step 5. |
| Free-account app limit reached | Remove another sideloaded app (not Marginalia). |
| Xcode account "session expired" or asks to sign in | Have them sign in again in Xcode › Settings › Accounts. Renewal can't work until they do. |
| *Signed until* didn't move after a refresh | Same as above: check the Apple ID in Xcode › Settings › Accounts, then `scripts/marginalia refresh --force`. |
| iPad app stopped opening | The signature ran out. `scripts/marginalia refresh --force` with the iPad nearby; projects are intact. |
| `auto-refresh on` refuses the folder | The repository is in Desktop, Documents, Downloads or iCloud Drive. Move it (Step 2) and run it again. |
| `auto-refresh status` says it points at a missing script | The repository was moved. Run `scripts/marginalia auto-refresh on` from its new place. |
| Mac: "Marginalia can't be opened" / "Not Opened" | Path A step 3. |
| Build fails with an unfamiliar error | The full log is in `build/logs/`. Read it before retrying. |

---

## Working on the code

- **Stack:** SwiftUI and UIKit, one iPad app that also runs on the Mac through Mac Catalyst. PDFKit
  for reading, PencilKit for ink, Vision for text recognition. No third-party dependencies.
- **Project file:** generated from `project.yml` by XcodeGen. `Marginalia.xcodeproj` and
  `Marginalia/Info.plist` are generated and ignored by git; change `project.yml`, not the project.
- **Build and test:** `scripts/marginalia test` (runs on the Mac build, which is faster and more
  reliable than the simulator). `scripts/marginalia xcode` generates the project and opens it in
  Xcode, where you can run it on an iPad simulator.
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

# Installing Marginalia

Marginalia isn't on the App Store, so installing it takes a few more steps than usual. This page
walks through them by hand. If you use an AI coding agent such as Claude Code, the quickest way is
to open this repository with it and say **"Set up Marginalia for me"**: it follows
[AGENTS.md](../AGENTS.md), asks which devices you want, and does the steps below for you.

- [On a Mac](#on-a-mac): download one file. No developer tools needed.
- [On an iPad](#on-an-ipad): needs a Mac with Xcode and an Apple ID (a free one works).

## On a Mac

Needs macOS 14 (Sonoma) or later, on an Apple silicon or Intel Mac.

1. Download `Marginalia-<version>.dmg` from the
   [latest release](https://github.com/Ishan-sa/marginalia/releases/latest).
2. Open it and drag **Marginalia** into **Applications**.
3. Open Marginalia from Applications. macOS says it can't check the app for malicious software,
   because the app isn't distributed through Apple's paid developer program. Click **Done**.
4. Open **System Settings › Privacy & Security**, scroll down to the message about Marginalia and
   click **Open Anyway**. Enter your Mac password and click **Open Anyway** again.

That's needed only once. To update, replace the app in Applications with the newer one; your
projects are kept.

## On an iPad

Apple only allows apps from the App Store, or apps installed from a Mac with Xcode. Installing from
Xcode is free, with one catch on a free Apple ID: **the app runs for 7 days at a time**, then has to
be reinstalled. Reinstalling keeps all your projects, and your Mac can do it automatically. A paid
Apple Developer account ($99/year) makes each install last a year.

### What you need

- A Mac with **Xcode 16 or later** (free from the Mac App Store; a large download).
- **XcodeGen**: with [Homebrew](https://brew.sh) installed, run `brew install xcodegen` in Terminal.
- An Apple ID, and a USB cable for the iPad.
- This repository on the Mac: `git clone https://github.com/Ishan-sa/marginalia.git`

### Steps

Run these in Terminal, inside the `marginalia` folder.

1. Check everything is ready:
   ```bash
   scripts/marginalia doctor
   ```
2. In Xcode, open **Settings › Accounts**, click **+**, choose **Apple ID** and sign in.
3. Connect the iPad with the cable, unlock it and tap **Trust**.
4. Install:
   ```bash
   scripts/marginalia ipad
   ```
   If it says Developer Mode is off: on the iPad, open **Settings › Privacy & Security › Developer
   Mode**, turn it on, restart, then run the command again.
5. On the iPad, open **Settings › General › VPN & Device Management**, tap your Apple ID and tap
   **Trust**. Marginalia now opens like any other app.
6. With a free Apple ID, let the Mac renew the app before the 7 days run out:
   ```bash
   scripts/marginalia auto-refresh on
   ```
   The Mac checks every few hours and reinstalls once the app is 5 days old, as long as the iPad
   is on the same Wi-Fi now and then. To renew by hand instead, run `scripts/marginalia refresh`.

**Never delete Marginalia from the iPad to "fix" it**: your projects live inside the app and would
be deleted with it. Reinstalling over it is always safe.

### If something goes wrong

Every command explains what failed and what to do next, and the full build log is in
`build/logs/`. The common cases are listed under *Troubleshooting* in [AGENTS.md](../AGENTS.md).

## Building the Mac app yourself

With Xcode and XcodeGen installed:

```bash
scripts/marginalia mac --install
```

A copy built on your own Mac opens without the security prompt. `scripts/marginalia dmg` packages
it as a disk image to share.

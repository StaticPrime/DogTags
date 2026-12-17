# DogTags

**ID badges, designed your way.**

DogTags is an ID badge designer for the Mac. Lay out the front and back of a card with text, pictures and shapes, stack them in layers with real transparency and blend modes, then print your badges or save them as PDF and PNG.

- Front and back of the card, each with its own background and layers
- Text, pictures, shapes and gradients, with opacity and 17 blend modes
- Standard card sizes (CR80, CR79, CR100, CR50, ID-2 and ID-3), event badges and custom sizes, landscape or portrait
- Magnetic stripe, contact chip and slot punch zones that show where artwork has to stay clear
- Templates of DogTags' own to start from
- Printing with the card size set for the printer

It saves badges as DogTags files (.dogtags) and exports PDF and PNG.

DogTags is free, needs no account and has no tracking. It runs inside Apple's app sandbox, and the only connection it makes itself is to GitHub, as it opens and when you ask, to see whether there's a new version. It runs on Macs with Apple silicon and macOS 14 Sonoma or later. It's written in Swift with AppKit and SwiftUI, and is part of the PuggleSoft family with [PuggleDocs](https://github.com/StaticPrime/PuggleDocs), [PuggleSheets](https://github.com/StaticPrime/PuggleSheets) and [PuggleSlides](https://github.com/StaticPrime/PuggleSlides).

## Features

### Designing

- **The window.** The layers of the side you're on are listed on the left, the card is in the middle, and the inspector is on the right, under the toolbar. On macOS 26 and later the toolbar, the sidebar and the inspector are Liquid Glass, as macOS draws them; the card itself always stays solid, so it looks as it will print.
- **Layers.** Everything on a card is a layer: text, a picture, a shape or a group of them. Layers stack from back to front, and Arrange ▸ Bring to Front, Bring Forward, Send Backward and Send to Back change the order. Group layers to move them as one, lock a layer so it can't be moved by accident, and hide one to see what's under it.
- **Transparency and blend modes.** Every layer has its own opacity and blend mode: Normal, Multiply, Screen, Overlay, Darken, Lighten, Color Dodge, Color Burn, Soft Light, Hard Light, Difference, Exclusion, Hue, Saturation, Color, Luminosity and Add (Glow). Pictures keep their own transparency, so a logo with a see-through background sits on the card as it should.
- **Text, pictures and shapes.** Insert ▸ Text (⇧⌘T), Image… (⇧⌘I) and Shape add them to the side you're on. Shapes and backgrounds take solid colors or linear and radial gradients.
- **Arranging.** Drag layers to move them, and resize and rotate them with their handles. Arrange ▸ Align and Distribute line several up, and Flip and Rotate turn them.
- **Measuring.** Rulers in millimeters or inches, guides to snap to, and lines for the safe area (where text should stay) and the bleed (where edge-to-edge artwork should reach), each in the View menu. DogTags ▸ Settings… (⌘,) sets the units for every window, and View ▸ Units for the window in front.
- **Undo.** Undo and redo for every change, one step at a time.

### Cards

- **Front and back.** Card ▸ Add Back Side makes a badge two-sided, and Card ▸ Front (⌘1) and Back (⌘2) switch between the sides. Each side has its own background, layers and zones.
- **Card sizes.** Card ▸ Card Size has CR80, the standard ID card (85.6 × 53.98 mm), CR79 for adhesive-backed cards, CR100, CR50, ID-2 and ID-3, event badges of 4 × 3 and 4 × 6 inches, and Custom Size… for any other. Card ▸ Orientation turns the card to landscape or portrait.
- **Zones.** Card ▸ Zones marks the parts of a card that artwork has to stay clear of: a magnetic stripe (with two or three tracks), a contact chip and a slot punch, each in its standard place. View ▸ Show Zones shows or hides them.

### Templates

- **New from Template.** File ▸ New from Template… (⇧⌘N) starts a badge from one of DogTags' own templates, ready to make your own.

### Files and output

- **DogTags files.** A badge is saved as a .dogtags file with its pictures inside, so it opens the same on another Mac. DogTags saves as you work, as Mac apps do.
- **PDF and PNG.** File ▸ Export as PDF… (⌥⌘E) and Export as PNG… save the badge for a print shop, a website or anywhere else.

### Printing

- **Print Badges.** File ▸ Print Badges… (⌘P) prints on any printer macOS can print to, through the printer's own macOS driver. DogTags sets the paper size to the card's size for the printer, so badges print at their real size instead of shrunk onto a page.

### Updates

- **Splash screen.** As it opens, DogTags shows its logo while it asks GitHub whether there's a new version. If GitHub hasn't answered within 5 seconds, DogTags opens without waiting for it.
- **Check for Updates.** DogTags ▸ Check for Updates…, under About DogTags, asks GitHub at once (a copy from the App Store asks the App Store). A new version shows in the banner and DogTags asks whether to install it; otherwise it says DogTags is up to date, or that the check went unanswered.
- **Automatic Updates.** DogTags ▸ Settings… (⌘,), on unless you turn it off. When DogTags opens and there's a new version, the splash screen says "DogTags is Updating" with a bar showing the download as it arrives, then an "Updating…" bar showing macOS's installer putting it in place, and the new version opens, with any badges that were waiting to open. macOS asks for an administrator's password to install it, as DogTags is installed for everyone on the Mac. Cancelling the download or the password dialog opens DogTags as it is, and that version isn't installed by itself again; the banner offers it instead.
- **Update banner.** With Automatic Updates off, a banner under the toolbar of each badge's window says when a new version is available. **Click Here** downloads and installs it the same way, then closes the open badges (saving them) and opens them again in the new version. **Dismiss** hides the banner until DogTags next opens.
- **Checked before it's installed.** An update is installed only if it's the file the release describes (its size and SHA-256), signed by the same developer as the copy that's running, and notarized by Apple.
- **App Store.** A copy from the App Store is kept up to date by the App Store. When the App Store has a new version, the banner says so, and Click Here opens DogTags' page there.

DogTags never opens by itself when you log in. If macOS reopens it after a restart, because it was open before, it opens as it does any other time.

Help ▸ Keyboard Shortcuts (⌘/) lists every keyboard shortcut.

## Privacy

Your badges and their pictures stay on your Mac, in the files you save. DogTags has no account, no analytics and no tracking.

The only connection DogTags makes itself is the update check. As it opens, and when you choose Check for Updates…, it reads a small file from GitHub that describes the newest release; if you install that version, the installer comes from GitHub too. The check sends nothing about you or your badges. A copy from the App Store asks the App Store instead. Printing goes through macOS to the printer you choose.

## Requirements

- A Mac with Apple silicon
- macOS 14 Sonoma or later
- Xcode 26 or later, to build it (developed with Xcode 27.2, Swift 6)

## Building and running

Open `DogTags.xcodeproj` in Xcode and run the **DogTags** scheme. Or, from the command line:

```sh
xcodebuild -project DogTags.xcodeproj -scheme DogTags -configuration Debug \
  -derivedDataPath build/DerivedData build
open build/DerivedData/Build/Products/Debug/DogTags.app
```

The app is sandboxed. The update installer inside it (`UpdateInstaller.xpc`, built by the UpdateInstaller target) isn't, since it installs updates in /Applications, which the sandbox can't change. Debug builds are signed to run on the Mac that built them, unless `Config/Signing.xcconfig` (which Git ignores) names a team, as `Config/Debug.xcconfig` describes; that signs the update installer too (`Config/UpdateInstaller.xcconfig`). Releases are signed by `Tools/make-installer.sh`. Debug builds don't update themselves.

The app icon is drawn by `Tools/make-icons.swift`:

```sh
swift Tools/make-icons.swift DogTags/Resources/Assets.xcassets/AppIcon.appiconset
```

### Installer

```sh
Tools/make-installer.sh
```

This builds `build/DogTags.pkg`, which installs DogTags.app in /Applications for all users (macOS asks for an administrator's password). The app runs on Macs with Apple silicon and macOS 14 or later, and Installer won't put it on an Intel Mac.

A local build is ad-hoc signed and the installer is unsigned. That's fine on the Mac that built it, but a copy that arrives by download, email or AirDrop is blocked the first time: the user has to click **Open Anyway** in System Settings ▸ Privacy & Security. To sign with a Developer ID and have Apple notarize the installer, set the variables described at the top of `Tools/make-installer.sh` before running it. Releases built on GitHub are signed and notarized this way when the repository has the Developer ID secrets (see below).

### Releasing a new version

Versions are MAJOR.MINOR.FIX. To release the next one, run this on `main`, up to date with GitHub and with everything committed:

```sh
Tools/release.sh            # a fix:          1.2.3 → 1.2.4
Tools/release.sh minor      # a minor update: 1.2.3 → 1.3.0
Tools/release.sh major      # a major update: 1.2.3 → 2.0.0
```

The script raises the version and the build number in the Xcode project, commits "Release version 1.2.4", tags it `v1.2.4` and pushes both. The tag starts the Release workflow on GitHub, which builds the installer with `Tools/make-installer.sh` and publishes it as a GitHub release. The installer keeps the same name in every release, so https://github.com/StaticPrime/DogTags/releases/latest/download/DogTags.pkg always downloads the newest one. `Tools/release.sh --dry-run` shows the next version without changing anything. The workflow doesn't run the tests, so run them (Tests, below) before releasing.

Each release also gets `update.json`, which describes the installer (its version, build, minimum macOS, address, size and SHA-256). DogTags reads https://github.com/StaticPrime/DogTags/releases/latest/download/update.json as it opens, to find new versions. Only a signed and notarized release can update copies already installed: the update installer turns down anything else.

To sign and notarize releases, add these secrets under the repository's Settings ▸ Secrets and variables ▸ Actions. Without them, releases are published unsigned, with a warning on the run.

| Secret | What it holds |
| --- | --- |
| `DEVELOPER_ID_P12_BASE64` | A .p12 file with the "Developer ID Application" and "Developer ID Installer" certificates and their private keys, base64-encoded (`base64 -i DeveloperID.p12 \| pbcopy`) |
| `DEVELOPER_ID_P12_PASSWORD` | The .p12 file's password |
| `NOTARY_API_KEY` | The text of an App Store Connect API key file (`AuthKey_….p8`), used to notarize |
| `NOTARY_KEY_ID` | That key's ID |
| `NOTARY_ISSUER_ID` | The issuer ID shown above the keys in App Store Connect |

## Tests

DogTagsKit, the package with the badge model, the .dogtags format and the renderer, has its own unit tests (Swift Testing). The update check lives there too, as PuggleUpdate, with tests of its own: versions, `update.json`, the App Store's answer, when to install, the installer's progress and who signed a package, among them the command that installs updates, run without an administrator, which must turn down an unsigned package.

```sh
swift test --package-path Packages/DogTagsKit
```

Debug launch arguments: `-DTSample YES` fills new badges with a sample design, front and back. `-DTOpenFile name.dogtags` opens a file from the app's temporary folder. `-DTSnapshot name.png` saves a picture of the badge's window (or of the About window) to the app's temporary folder and quits; `-DTSnapshotPrint YES` prints it too, in base64, for when that folder can't be read from outside. Combine it with `-DTWindowWidth`, `-DTWindowHeight`, `-DTZoom 4` (400%), `-DTSide back`, `-DTSelect 2` (the second layer from the back), `-DTAppearance dark`, `-DTHideSidebar YES`, `-DTHideInspector YES` and `-DTShowAbout YES`, which opens the About window. `-DTBehind colors` (or `dark`) puts a window of colors under the pictured one, to show the glass, and `-DTFrostedGlass YES` shows the glass as macOS 14 and 15 do.

For updates: `-UpdateDemo splash|downloading|waiting|installing|restarting|banner|appstore` shows that part of updating with made-up values and no network (combine `banner` with `-DTSnapshot`), and `-UpdateDemo relaunch` opens a new copy of the app and quits, as the end of an update does. `-UpdateFeedURL <address of an update.json>` makes a debug build check there (a server on this Mac can serve one over plain HTTP); with `-UpdateDryRun YES` too, the update installer only checks the downloaded package, as it does before asking for a password, then the installation is acted out without the password dialog (nothing is installed) and the app opens a new copy of itself, as it does after a real update. `-UpdateAppStoreBundleID <bundle identifier>` asks the App Store about that app instead, as a copy from the App Store would. `-ShowsSplash NO` opens without the splash screen, as snapshots do.

## Project layout

```
DogTags/                  the app
  App/                    main.swift, the app delegate, the debug launch options and the sample design
  Document/               the badge document and the document controller
  Editor/                 DesignController (every change, and undo) and EditorState (what the panels watch)
  Canvas/                 the card canvas: drawing, the mouse and keyboard, typing, overlays
  Sidebar/                the layers list
  Inspector/              the inspector
  Printing/               printing on the card's own paper, and the PDF and PNG exports
  UI/                     the window and its toolbar, the menu bar, the template chooser, the shortcuts panel, glass,
                          About and Settings
  Updates/                the update check, the splash screen and the update banner
  Resources/              the asset catalog (the app icon)
Packages/DogTagsKit/      the badge model, the .dogtags format and the renderer, and PuggleUpdate
UpdateInstaller/          the XPC service that installs updates
Config/                   signing for debug builds
Tools/                    make-icons.swift, make-installer.sh and release.sh
.github/workflows/        release.yml (builds and publishes releases) and cla.yml (asks contributors to sign the CLA)
```

## How it works

- **The model** measures in millimeters from the card's top-left corner, with y running down; type sizes and line widths are in points. A design holds the card's size and orientation, the front and, if it has one, the back; each side holds its background, its layers from back to front, and its zones. A layer has its content (text, a picture, a shape or a group), its place (frame, rotation and flips), opacity, blend mode, and whether it's locked or hidden.
- **Drawing** is one renderer for the canvas, export and printing, so what's on screen is what prints. It draws into any Core Graphics context set up in millimeters: the window, a picture at the printer's resolution, or a PDF page.
- **Edits** go through one controller that records the design and the selection before and after, so undo and redo restore exactly what was there. Dragging updates live and records one step when the mouse comes up.
- **DogTags files** are ZIP archives holding the design as JSON and the pictures it uses.
- **Updates.** The splash screen holds back what opening would do (an untitled badge, or badges opened from the Finder) until the update check is done. The check reads the newest release's `update.json`, with a 5-second limit and nothing cached. A newer version's installer is downloaded into the app's own container and checked against the size and SHA-256 in `update.json`. The sandboxed app can't change /Applications, so it hands the file to the update installer, an XPC service inside the app that runs outside the sandbox and takes connections only from the app it's inside. The service checks that the package is signed with a Developer ID Installer certificate of the same team as itself and that Gatekeeper accepts it (it's notarized), then runs AppleScript's `do shell script … with administrator privileges`, which is where macOS asks for the password. That command, as root, copies the package into a new folder only root can change, checks it again there, and runs macOS's `installer`, whose progress the service passes to the "Updating…" bar. Afterwards the service makes sure /Applications holds the new version, and DogTags opens it in place of itself.

## Contributing

Bug reports, ideas and pull requests are welcome. Before your first pull request is merged, you sign the [PuggleSoft Contributor License Agreement](CLA.md) by posting one comment, and a bot walks you through it. See [CONTRIBUTING.md](CONTRIBUTING.md). [LICENSING.md](LICENSING.md) lists where DogTags' code comes from, and [PRINTERS.md](PRINTERS.md) is about the printer catalog.

## License

Copyright © 2026 PuggleSoft.

DogTags is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License, version 3, as published by the Free Software Foundation. It is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See [LICENSE](LICENSE) for the full terms.

The names of printer makers and their printers are trademarks of their owners, used here only to say which printers DogTags works with.

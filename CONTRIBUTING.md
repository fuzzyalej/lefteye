# Contributing to Lefteye

This article explains how to build Lefteye, run its tests, and send a change. To learn how the code works, read [docs/architecture.md](docs/architecture.md). To change a theme, read [docs/themes.md](docs/themes.md).

## Requirements

- macOS 15 or later.
- Xcode 16 or later, which includes Swift 6.
- [XcodeGen](https://github.com/yonaskolb/XcodeGen), to create the Xcode project: `brew install xcodegen`.
- A network connection for the first build. Swift Package Manager downloads [swift-markdown](https://github.com/swiftlang/swift-markdown) 0.9.0, the only dependency.
- About 1.5 GB of free memory for the test suite.

## Build and run

1. Clone the repository:

   ```sh
   git clone https://github.com/fuzzyalej/lefteye.git
   cd lefteye
   ```

1. Create the Xcode project from `project.yml`:

   ```sh
   xcodegen
   ```

   Git ignores `Lefteye.xcodeproj`. Run `xcodegen` again after you add or remove files in `App/`, `AppTests/`, `CLI/`, or `QuickLook/`, or after you change `project.yml`.

1. Build the app:

   ```sh
   xcodebuild -scheme Lefteye -derivedDataPath build build
   ```

1. Open the app:

   ```sh
   open build/Build/Products/Debug/Lefteye.app
   ```

You can also open `Lefteye.xcodeproj` in Xcode and run the **Lefteye** scheme.

## Project layout

| Folder | Content |
|---|---|
| `App/` | The app: menus, document window, and Settings. A thin shell around `LefteyeUI`. |
| `CLI/` | The `lefteye` command. The app carries it in `Lefteye.app/Contents/Helpers`. |
| `QuickLook/` | The Quick Look preview extension, with its `Info.plist` and entitlements. The app carries it in `Lefteye.app/Contents/PlugIns`. |
| `Package/Sources/LefteyeCore/` | Source text, blocks, rendering, the position map, and the page model. Foundation only. |
| `Package/Sources/LefteyeUI/` | The page in TextKit 2, themes, images, tables, front matter, and printing. |
| `Package/Sources/LefteyeCommand/` | Argument parsing and paths for the `lefteye` command. |
| `Package/Sources/PageSnapshot/` | `page-snapshot`, which draws a page to PNG files without a window. |
| `Package/Tests/`, `AppTests/` | Tests and their fixtures. |
| `packaging/`, `scripts/` | The Homebrew formula template, the release script, the packaging test, and the screenshot script. See [docs/releasing.md](docs/releasing.md). |

## Run the tests

Run the first two commands before every pull request. Run the other two when you change the terminal command or the packaging.

| Command | What it tests | What it needs and touches |
|---|---|---|
| `swift test --package-path Package --no-parallel` | `LefteyeCore`, `LefteyeUI`, and `LefteyeCommand` | About 1.5 GB of memory. Windows stay off screen. The printing tests print to PDF files in a temporary folder, with no printer and no print panel. Nothing else outside the repository. Takes about 10 minutes. |
| `xcodebuild -scheme Lefteye -derivedDataPath build test` | The Settings, menu, and Quick Look settings tests in `AppTests/` | Run `xcodegen` first. The tests use their own preferences and a stand-in for the default app, so your settings don't change. |
| `sh CLI/test.sh` | The `lefteye` command | Quit Lefteye first. The test builds a copy with the bundle identifier `com.lefteye.Lefteye.cli-test` in a temporary folder, and opens its windows for about 30 seconds. Don't type while it runs. To check window names, your terminal needs Accessibility permission. Without it, the test skips those checks. Afterward it removes the copy and its preferences. It doesn't change `/usr/local/bin`. |
| `sh packaging/test.sh` | The release build, disk image, and Homebrew formula | Needs Homebrew, a committed working tree, and Accessibility and Automation permission for your terminal. `lefteye` must not be installed with Homebrew. The test writes to `build/release` and `packaging/lefteye.rb`, installs the formula from a temporary tap named `lefteye-test/local`, and opens a copy of the app with the bundle identifier `com.lefteye.packaging-test`. It removes the formula and the tap afterward, even if a step fails. |

Always add `--no-parallel`. The tests are written and checked to run one at a time. Many of them drive a text view on the main thread, and some share the system find pasteboard.

To run one group of tests, add `--filter`, for example `swift test --package-path Package --no-parallel --filter PositionMap`.

### Speed tests

The speed tests check the speed budgets for opening, typing, scrolling, reverting, replacing, and restyling large files, and for typing in large blocks. They run only in a release build, and only when `LEFTEYE_SPEED` is set:

```sh
LEFTEYE_SPEED=1 swift test --package-path Package -c release --no-parallel --filter SpeedTests
```

They take several minutes, need about 1.7 GB of memory, and keep their windows off screen. Each result is a `SPEED` line in the output. To test only some files, set `LEFTEYE_SPEED_FILES` to a comma-separated list of `fixtures100K`, `fixtures1000K`, `fixtures5000K`, and `dense5000K`. Two tests ignore this list and always run: `replaceAll`, and `keystrokeInLargeBlock`, which types in a 5,000-row table, a 20,000-line code block, and a line of about 500 KB.

Run the speed tests when you change how the page opens, lays out, or applies edits, or how a block renders.

### Check the Quick Look preview

The `PagePreviewTests` suite tests the preview page. To see the preview in Quick Look, build the app, and then run:

```sh
qlmanage -p docs/images/sample.md
```

A Debug build registers its Quick Look extension with macOS, so it can take over from an installed Lefteye. When you're done, remove the registration:

```sh
pluginkit -r build/Build/Products/Debug/Lefteye.app/Contents/PlugIns/LefteyeQuickLook.appex
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u build/Build/Products/Debug/Lefteye.app
```

To see which extension macOS uses, run `pluginkit -m -v -p com.apple.quicklook.preview | grep -i lefteye`.

## Update the README screenshots

`page-snapshot` draws every screenshot in the README from a sample file in `docs/images/`:

| Screenshot | Sample | Options |
|---|---|---|
| `screenshot.png` | `sample.md` | None. The Plain theme. |
| `editing.png` | `release-checklist.md` | `--active "Run the packaging"`, which opens the second list item for editing. |
| `blocks.png` | `handbook.md` | None. The inline image is `docs/icon/lefteye-512.png`. |
| `theme-chapter.png`, `theme-console.png`, `theme-lamp.png`, `theme-draft.png` | `field-notes.md` | `--theme <id> --width 720`, then resized to 800 pixels wide. |

Each screenshot has a dark version with the same name and `-dark` at the end, such as `editing-dark.png`.

To draw all of them again, run:

```sh
sh scripts/screenshots.sh
```

The script builds `page-snapshot`, overwrites the PNG files in `docs/images/`, and prints their paths. It needs only `swift` and `sips`, which comes with macOS. Open each new file and check it before you commit it. To keep the repository small, keep each file under about 400 KB.

To change a screenshot, edit its sample file or its line in `scripts/screenshots.sh`. For more `page-snapshot` options, see [docs/themes.md](docs/themes.md#check-a-theme).

## Code rules

- **No inline comments.** Name types, functions, and values so that the code explains itself.
- **Every drawing value comes from `Theme`.** Fonts, sizes, spacing, and colors live in `themes.json`. Drawing code has no literal values.
- **TextKit 2 only.** Never call `NSTextView.layoutManager`. It switches the view to TextKit 1 for good.
- **Swift 6 with strict concurrency.** Build without warnings.
- **UTF-16 offsets.** Every source and display offset is a UTF-16 `Int` offset. Text in memory uses `\n` line endings only.
- **Never change bytes the user didn't edit.** Lines outside an edit keep their exact bytes, including encoding, byte order mark, and line endings.
- **No new dependencies** without discussion in an issue first.

## Commits and pull requests

- Put one feature or one fix in each commit. Each commit builds and passes its tests.
- Write a plain title that says what the change does, such as `Keep callout headers in selections`. Don't add a prefix such as `feat:` or `fix:`.
- Add a test that fails without your change.
- In the pull request, say what you changed, why, and how you tested it. For a change you can see, add a screenshot in light and dark.

## Report a security issue

Don't open a public issue. Report it privately, as described in [SECURITY.md](SECURITY.md).

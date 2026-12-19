# Releasing

This article explains how to build a Lefteye release, publish it on GitHub, and update the Homebrew tap.

A release has two downloads:

- `Lefteye-<version>.tar.gz` holds `Lefteye.app`. The Homebrew formula installs it.
- `Lefteye-<version>.dmg` holds `Lefteye.app` and a link to the Applications folder.

Lefteye has no Apple Developer ID. The app is signed ad hoc and isn't notarized. Homebrew doesn't quarantine formula downloads, so the formula installs the app without a Gatekeeper prompt. macOS blocks the first launch from the disk image until the user selects **Open Anyway**.

## Prerequisites

- macOS 15 or later, with Xcode and the Xcode Command Line Tools.
- XcodeGen: `brew install xcodegen`.
- The GitHub CLI, signed in with push access to `fuzzyalej/lefteye` and `fuzzyalej/homebrew-tap`.
- Accessibility and Automation permission for your terminal, under **System Settings** > **Privacy & Security**. The packaging test reads window names through System Events. macOS asks the first time you run it.
- A committed working tree. `scripts/release.sh` stops if tracked files have uncommitted changes.
- No Homebrew install of `lefteye`, and no tap named `lefteye-test/local`. The packaging test stops if either exists. Run `brew uninstall lefteye` first if needed.

## Build and test the release

1. In `project.yml`, set `MARKETING_VERSION` to the new version and increase `CURRENT_PROJECT_VERSION` by one.
1. Commit the change and push it to `main`.
1. Run the packaging test:

   ```sh
   sh packaging/test.sh
   ```

   The test runs `scripts/release.sh`, then checks the app, the disk image, and the formula. In each copy of the app, it checks that the Quick Look extension is there, with its resources and its sandbox entitlements. It installs the formula from a temporary local tap and checks the installed app's signature and quarantine attribute. It then opens a file in a copy of the app in a temporary folder. The copy has the bundle identifier `com.lefteye.packaging-test` and no Quick Look extension, so the test doesn't touch your Lefteye preferences, Open Recent list, or Quick Look previews. The test uninstalls the formula afterward. It removes the tap afterward, even if a step fails. The last line is `PASS`.

`scripts/release.sh` builds the Release configuration for Apple silicon and Intel (`arm64` and `x86_64`), and checks that the app, the `lefteye` command, and the Quick Look extension hold both architectures. It signs all three ad hoc. It signs the Quick Look extension with the entitlements from the build, because macOS loads a Quick Look extension only if it's sandboxed. It writes these files to `build/release`:

- `Lefteye-<version>.tar.gz`
- `Lefteye-<version>.dmg`

It also writes the formula to `packaging/lefteye.rb`, with the release URL and the SHA-256 of the tarball. Git ignores this file. Builds aren't byte-for-byte reproducible, so upload the tarball from the same run that wrote the formula.

The formula installs the tarball's single top-level entry, `Lefteye.app`. If you add another file to the tarball, such as `LICENSE`, change the formula to use `prefix.install "Lefteye.app"`.

## Publish the release on GitHub

1. Tag the commit and push the tag:

   ```sh
   version=0.1.0
   git tag "v$version"
   git push origin "v$version"
   ```

1. Save the release notes from the next section as `release-notes.md` outside the repository, then create the release and upload both files:

   ```sh
   gh release create "v$version" \
       "build/release/Lefteye-$version.dmg" \
       "build/release/Lefteye-$version.tar.gz" \
       --repo fuzzyalej/lefteye \
       --verify-tag \
       --title "Lefteye $version" \
       --notes-file /path/to/release-notes.md
   ```

In the release notes, put both install methods before the download links:

```markdown
Install with Homebrew:

    brew install fuzzyalej/tap/lefteye

The formula has no bottle, so Homebrew may ask for the Xcode Command Line Tools. If you already ran **Install Terminal Command** in Lefteye, remove `/usr/local/bin/lefteye` first, or run `brew link --overwrite lefteye` after the install.

Or download the disk image. Lefteye isn't notarized, so macOS blocks it the first time you open it. To open it:

1. Drag Lefteye to Applications and open it. Select **Done** when macOS warns you.
1. Open **System Settings** > **Privacy & Security**.
1. Under **Security**, select **Open Anyway**, then confirm.
```

After the install steps, copy the **Known limits** list from the README into the release notes.

## Update the Homebrew tap

1. Clone the tap and copy the formula into it:

   ```sh
   version=0.1.0
   tap=$(mktemp -d /tmp/lefteye-tap.XXXXXX)
   gh repo clone fuzzyalej/homebrew-tap "$tap/clone"
   cp packaging/lefteye.rb "$tap/clone/Formula/lefteye.rb"
   ```

1. Commit and push:

   ```sh
   cd "$tap/clone"
   git add Formula/lefteye.rb
   git commit -m "lefteye $version"
   git push
   ```

1. Check the published formula:

   ```sh
   brew update
   brew install fuzzyalej/tap/lefteye
   lefteye --version
   brew audit --strict --online fuzzyalej/tap/lefteye
   ```

   If Lefteye is already installed, run `brew upgrade lefteye` instead of `brew install`.

1. Delete the temporary folder: `rm -rf "$tap"`.

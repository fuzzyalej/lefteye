# Lefteye

<img src="docs/icon/lefteye-512.png" alt="Lefteye icon" width="96">

Lefteye is a native macOS app that opens a markdown file as a typeset page and lets you edit it in place.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/screenshot-dark.png">
  <img src="docs/images/screenshot.png" alt="Lefteye showing a markdown plan with a heading, a note, a task list, a table, and a code block" width="808">
</picture>

## What it does

- **Read a finished page.** A file opens as a typeset document, with no split view and no preview pane. Tables, images, callouts, task lists, and front matter are drawn as part of the page.
- **Click to edit.** Click a paragraph to edit it. Press Escape to go back to reading.
- **Symbols only where you type.** Markdown symbols such as `##` and `**` appear only in the block you're editing. They hang in the margin, so the text doesn't move.
- **Plain markdown stays plain.** Lefteye saves a normal `.md` file. It changes only the lines you edit, and it keeps the file's encoding and line endings.
- **Works with VoiceOver.** VoiceOver reads headings, lists, checkboxes, links, tables, images, and callouts, with rotors for headings, links, tables, and images.

## Install

### Install with Homebrew

```sh
brew install fuzzyalej/tap/lefteye
```

This installs the app and the `lefteye` command. To find Lefteye in Spotlight and in the Applications folder, link it there:

```sh
ln -sfn "$(brew --prefix lefteye)/Lefteye.app" /Applications/Lefteye.app
```

If `/Applications/Lefteye.app` already exists, remove it first.

### Install from the disk image

Lefteye isn't notarized by Apple, so macOS blocks it the first time you open it.

1. Download `Lefteye-<version>.dmg` from the [releases page](https://github.com/fuzzyalej/lefteye/releases).
1. Open the disk image and drag **Lefteye** to **Applications**.
1. Open Lefteye. When macOS says it can't verify the app, select **Done**.
1. Open **System Settings** > **Privacy & Security**.
1. Under **Security**, select **Open Anyway** next to the message about Lefteye.
1. Select **Open Anyway** again, and enter your password if macOS asks for it.

You only do this once.

## Open files from Terminal

Homebrew installs the `lefteye` command for you. If you installed from the disk image, choose **Lefteye** > **Install Terminal Command**. This links the command at `/usr/local/bin/lefteye`. If Lefteye can't write there, it shows a `sudo` command to copy and run.

```sh
lefteye README.md
lefteye notes.md todo.txt
lefteye --version
```

The command opens markdown and other text files. It shows an error for a file it can't open.

## Themes

Choose a theme in **Settings** > **Appearance**. Every theme has a light and a dark version.

| Theme | Made for |
|---|---|
| Plain | Everything. A calm page that looks like a finished document. This is the default. |
| Chapter | Long reading. A narrow column, large text, and indented paragraphs. |
| Manual | Dense technical documents. Small text, a wide column, and ruled tables. |
| Console | Terminal users. One typeface, one size, on a character grid. |
| Lamp | Low light. A dim, warm page with very little blue. |
| Clear | High legibility. Wide letters, open lines, and at least 7:1 contrast. |
| Briefing | Plans and proposals. Big headings in the margin, so you find your place fast. |
| Draft | First drafts. Typewriter letters and double-spaced lines. |

## Settings

Open **Lefteye** > **Settings** (Command-Comma). Changes apply at once to every open window.

- **Appearance:** theme, light or dark, text size, page width, dimming bright images in dark mode, and wrapping long code lines.
- **Editing:** spelling check, and smart quotes and dashes.
- **Files:** open markdown files with Lefteye by default, load images from the web, and reopen files from last time.
- **Terminal:** install the `lefteye` command.

## Keyboard shortcuts

### Files and windows

| Action | Shortcut |
|---|---|
| New document | Command-N |
| Open a file | Command-O |
| Save | Command-S |
| Duplicate | Command-Shift-S |
| Close the window | Command-W |
| Settings | Command-Comma |
| Lefteye Help | Command-Question mark |

**Help** > **Lefteye Help** opens this page.

### Reading

| Action | Shortcut |
|---|---|
| Start editing | Return, or click |
| Stop editing | Escape |
| Open a link | Command-click |
| Make text bigger | Command-Plus |
| Make text smaller | Command-Minus |
| Actual text size | Command-0 |
| Select all | Command-A |
| Copy as markdown | Command-C |

### Writing

| Action | Shortcut |
|---|---|
| Bold | Command-B |
| Italic | Command-I |
| Link | Command-K |
| Toggle checkbox | Command-L |
| New paragraph, or continue a list or quote | Return |
| Line break in the same paragraph | Shift-Return |
| Indent or outdent a list item | Tab or Shift-Tab |
| Undo or redo | Command-Z or Command-Shift-Z |
| Cut or paste | Command-X or Command-V |

Bold, Italic, Link, and Toggle Checkbox are also in the **Format** menu.

### Find and replace

| Action | Shortcut |
|---|---|
| Find | Command-F |
| Find and replace | Command-Option-F |
| Find next | Command-G |
| Find previous | Command-Shift-G |
| Use selection for find | Command-E |
| Jump to selection | Command-J |

Find searches the text you see. If that text has no match, it searches the markdown source. To always search the source, choose **Edit** > **Find** > **Search Markdown Source**. Replacing a word that is bold or a link keeps it bold or a link.

## Privacy

Lefteye works offline. It makes no network requests, except to load a web image in a document after you click it. If you set **Load images from the web** to **Always**, Lefteye loads every web image in a document when you open it. Image requests carry no cookies and no personal details.

## Requirements

macOS 15 or later, on Apple silicon or Intel.

## Known limits

- Very large single tables or code blocks are slow to edit.
- Very long single lines are slow.
- An `<img>` tag inside a paragraph shows as HTML.
- Saving a 60,000-line file with mixed line endings can be slow after you paste a moved section.
- Printing isn't available yet.
- Lefteye is tested on macOS 27. It should work on macOS 15 or later.

## Why Lefteye?

Odin gave one of his eyes for a drink from Mímir's well, because its water let him see what others couldn't. The old texts never say which eye. We like to think it was the left. Seeing your markdown clearly should cost a lot less.

## Contribute

To build Lefteye and run its tests, see [CONTRIBUTING.md](CONTRIBUTING.md). To report a security issue, see [SECURITY.md](SECURITY.md).

Lefteye is released under the [MIT license](LICENSE).

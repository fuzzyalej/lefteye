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
- **Files stay live.** When another app changes an open file, such as an editor, a script, or `git checkout`, the page updates in place and keeps your place. A bar in the margin marks each changed or added block, and a dot marks where blocks were removed. The marks fade after a few seconds. If you have unsaved edits, Lefteye asks which version to keep when it saves.
- **Works with VoiceOver.** VoiceOver reads headings, lists, checkboxes, links, tables, images, and callouts, with rotors for headings, links, tables, and images.
- **Print the page.** Choose **File** > **Print** to print the typeset page, not the markdown. It prints in the window's theme, in its light look, on white paper. Wide tables and tall images shrink to fit the page.
- **Preview in Finder.** Select a markdown file in Finder and press Space. Quick Look shows the typeset page in your theme, in light or dark mode to match your Mac. You can't edit in the preview. To open the file instead, press Command-Down Arrow. See [Open files from Finder](#open-files-from-finder).

When you click a block, it shows its markdown. The list number, the `**` around bold text, and the link address appear only there, and the number hangs in the margin:

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/editing-dark.png">
  <img src="docs/images/editing.png" alt="A numbered list item open for editing. Its number, bold markers, and link syntax show in gray, and the number sits in the left margin. The other blocks show no symbols." width="808">
</picture>

Front matter, callouts, tables, and images are part of the page. An image can also sit inside a sentence, as markdown or as an HTML `<img>` tag:

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/blocks-dark.png">
  <img src="docs/images/blocks.png" alt="A page with front matter shown as a row of properties, the Lefteye icon inside a sentence, an Important callout, and a table with three columns" width="808">
</picture>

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

### Turn on Quick Look previews

macOS finds the Quick Look preview after you open Lefteye once. If Space still shows plain text, open **System Settings** > **General** > **Login Items & Extensions**, select **Quick Look**, and turn on **Lefteye**.

## Open files from Finder

1. In Lefteye, open **Settings** > **Files** and turn on **Open markdown files with Lefteye by default**.
1. In Finder, select a markdown file:
   - Press **Space** to preview it.
   - Press **Command-Down Arrow** to open it in Lefteye.

Space always opens Quick Look. macOS doesn't let an app open a file from it.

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

Here is the same page in four of the themes:

<table>
<tr>
<td><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/theme-chapter-dark.png">
  <img src="docs/images/theme-chapter.png" alt="Notes in the Chapter theme: a serif typeface, an italic second heading, and a tip between two thin rules" width="400">
</picture></td>
<td><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/theme-lamp-dark.png">
  <img src="docs/images/theme-lamp.png" alt="Notes in the Lamp theme: a warm, dim page with warm-colored headings, round checkboxes, and a tip on a rounded panel" width="400">
</picture></td>
</tr>
<tr>
<td><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/theme-draft-dark.png">
  <img src="docs/images/theme-draft.png" alt="Notes in the Draft theme: typewriter letters, double-spaced lines, and a tip with a bar on its left" width="400">
</picture></td>
<td><picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/theme-console-dark.png">
  <img src="docs/images/theme-console.png" alt="Notes in the Console theme: one monospaced typeface, the title on a colored bar, text checkboxes, and a tip in a framed box" width="400">
</picture></td>
</tr>
</table>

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
| Page setup | Command-Shift-P |
| Print | Command-P |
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

- Clicking into a very large table or code block, such as one with thousands of rows or lines, causes a short pause. Clicking into a paragraph of hundreds of kilobytes takes about half a second.
- Pressing Return inside a paragraph of hundreds of kilobytes is slow.
- A file with a paragraph of hundreds of kilobytes near the top takes about 1.5 seconds to show.
- While you edit a very large block, its long lines wrap early, every few hundred words. They wrap normally again when you stop editing. A very long line without spaces can still be slow to edit.
- When you print, a table row or front matter taller than a page is cut at the page edge.
- Saving a 60,000-line file with mixed line endings can be slow after you paste a moved section.
- Quick Look previews show local images as their alt text, because macOS doesn't let the preview read other files. Web images also show as alt text. The preview never loads them.
- Quick Look previews show the first 64 KB or so of a large file, and say so at the end.
- Quick Look previews use your theme, but not your text size, page width, or **Light** or **Dark** choice.
- When another app rewrites most of an open file, Lefteye builds the page again: the window scrolls to the top and Undo starts over. After a smaller outside change, the first Undo reverts that change, and the next Undo reverts your own edits.
- If an open file is deleted, the window keeps showing it. Your next edit saves it again at the same place.
- After you move an open file to another folder, its relative image paths still point to the old folder until you reopen the file.
- Lefteye is tested on macOS 27. It should work on macOS 15 or later.

## Why Lefteye?

Odin gave one of his eyes for a drink from Mímir's well, because its water let him see what others couldn't. The old texts never say which eye. We like to think it was the left. Seeing your markdown clearly should cost a lot less.

## Contribute

To build Lefteye and run its tests, see [CONTRIBUTING.md](CONTRIBUTING.md). To report a security issue, see [SECURITY.md](SECURITY.md).

Lefteye is released under the [MIT license](LICENSE).

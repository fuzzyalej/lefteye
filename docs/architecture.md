# Architecture

This article explains how Lefteye turns a markdown file into a page you can edit, and how an edit gets back to the file. Read it before you change `LefteyeCore` or the page in `LefteyeUI`.

## The source text is the only truth

Lefteye keeps one copy of the document: the file's text. Everything on screen is a projection of that text.

- The page never holds state that the text doesn't. If you throw the page away and build it again from the text, you get the same page.
- Every edit changes the text first. The page then updates only the blocks that changed.
- A position map links each character on screen to its place in the text. Selection, copy, find, and undo go through it.

Lefteye hides markdown symbols by removing them from the displayed text, not by making them invisible. TextKit 2 handles hidden characters poorly, and removed characters can't be selected by accident.

## Modules

| Module | Depends on | Job |
|---|---|---|
| `LefteyeCore` | Foundation, swift-markdown | Source text, blocks, rendering to display text, the position map, the page model, and reading `<img>` tags. No AppKit, so it's fast to test. |
| `LefteyeUI` | `LefteyeCore`, AppKit | Draws the page in one `NSTextView` with TextKit 2, handles input, holds themes, and prints the page. |
| `LefteyeCommand` | Foundation | Arguments and paths for the `lefteye` command. |
| `PageSnapshot` | `LefteyeCore`, `LefteyeUI` | The `page-snapshot` tool, which draws a page to PNG files without a window. |
| App target | `LefteyeUI`, `LefteyeCommand` | A thin shell: menus, Settings, and the terminal command installer. The document class, `MarkdownDocument`, and its print operation are in `LefteyeUI`. |
| `LefteyeQuickLook` | `LefteyeUI`, QuickLookUI | The Quick Look preview extension. See [Quick Look](#quick-look). |

## Offsets

Every offset in Lefteye is a UTF-16 `Int` offset, the unit that `NSString` and `NSTextView` use. Source offsets count into the source text. Display offsets count into a block's displayed text. In memory, the source uses `\n` line endings only.

No offset ever falls inside a grapheme cluster, such as an emoji with a skin tone or a letter with a combining accent. The position map moves offsets to cluster boundaries.

## SourceText

`SourceText` reads the file's bytes and writes them back.

- **Decoding.** It reads a byte order mark if there is one, then tries UTF-8, then Windows-1252, then ISO Latin 1. UTF-8 and UTF-16 are checked strictly, so invalid bytes fall through to the next encoding instead of being repaired.
- **Line endings.** It replaces `\r\n` with `\n` and records the ending of each line. A file with one kind of ending is saved with that ending on every line. A file without line endings uses `\n`.
- **Encoding.** `encode(_:changes:)` writes the text in the original encoding, with the original byte order mark. If the text holds a character that the encoding can't represent, it throws `SourceTextError.notRepresentable`, and the app offers to save as UTF-8 through `convertedToUTF8()`.

The result: a file you open and save without editing is byte for byte the same.

### Mixed line endings

A file can mix `\r\n` and `\n`. When it saves, every line you didn't edit gets its original ending back, and new or changed lines get the file's most common ending. To know which lines you edited, `SourceText` uses tracked edit ranges:

1. `PageModel.changes`, a `SourceChanges` value, records which source ranges changed since the file was read, as pairs of an original range and a current range. Each edit step, including undo and redo, merges into the list in one linear pass.
1. `encode(_:changes:)` turns the ranges into windows of lines. Lines between windows map one to one to the original lines and keep their endings. Each such line is checked to be byte for byte the same as the original.
1. Inside a window, it skips the lines that are the same at the start and end, then diffs the rest. It first estimates the edit distance from a count of lines. If the diff would take too long, it matches lines by position when both sides have the same number of lines. Otherwise those lines get the most common ending.
1. If the ranges don't fit the text, it uses one window for the whole file.

Two edits far apart in a large file stay cheap, because only the lines near each edit are diffed. A large window, such as a long section moved by cut and paste, is the slow case.

## BlockParser

`BlockParser.parse` splits the source into blocks. It uses swift-markdown (cmark-gfm) to find them, then corrects ranges that swift-markdown reports wrong, such as a setext heading that ends one line late.

A `Block` has three parts:

- `kind`: `heading(level)`, `paragraph`, `code(language:)`, `table`, `image`, `html`, `rule`, `frontMatter`, or `linkDefinitions`.
- `containers`: the quotes, callouts, and list items around the block, from the outside in. A list item records its marker: `bullet`, `ordered(number)`, or `task(done:)`.
- `range`: the source range. Every block covers whole lines.

Each list item is its own block, so clicking one item doesn't open the whole list. A line that holds only prefixes, such as a blank `>` line in a quote, becomes an empty paragraph block, so you can click it and type.

Very deep nesting, such as 100,000 `>` characters, would overflow the stack in swift-markdown. Parsing runs on a thread with a large stack, and nesting past a limit is escaped before it's parsed.

## BlockRenderer and PositionMap

`BlockRenderer` turns a block into a `RenderedBlock`:

- `text`: what the page shows.
- `runs`: style ranges in `text`, such as `strong`, `emphasis`, `code`, `link`, and `symbol`.
- `map`: the `PositionMap` between `text` and the block's source.
- `isActive`: whether the block is the one being edited.

A block renders in one of two ways:

| | Inactive block | Active block |
|---|---|---|
| Markdown symbols | Removed | Shown, with the `symbol` style |
| Hard-wrapped lines | Joined with a space | Kept as typed |
| Container prefixes such as `> ` and `- ` | Removed | Shown |
| Code fences | Removed. The content shows as code. | Shown |
| Tables, front matter, and block images | One object character, drawn by the page | The source, in the code font |

In an active [large block](#large-blocks), long lines are also split into shorter display lines. See [Long lines](#long-lines).

Reference links work in every block, because the renderer gets the document's link definitions. All blocks render in one batch that swift-markdown parses at once, which is much faster than one parse per block.

### The position map

A `PositionMap` is a list of pieces. Each piece links a source range to a display range:

- A **copied** piece shows the source as is. Offsets inside it map one to one.
- A **replaced** piece shows something else, such as a space for a line break, or `&` for `&amp;`. Offsets inside it map to its start.

Source that no piece covers, such as `**`, isn't displayed. The map also records each inline element, such as a strong run or a link, with its source range, its content range, and its display range.

The map answers these questions:

| Method | Answer |
|---|---|
| `display(forSource:)` | Where a source offset shows. A removed symbol maps to the position where the text continues. |
| `source(forDisplay:)` | Where a display offset is in the source. |
| `sourceRange(forDisplay:)` | One source range for a selection, including the symbols of every element whose displayed text is fully selected. Copy uses it. |
| `sourceRanges(forDisplay:)` | The source ranges to delete for a selection. It keeps the symbols of elements that are only partly selected. |
| `insertionOffset(replacing:)` | Where typed text goes when it replaces a selection. See [Insertion offset](#insertion-offset). |

When a selection includes a line break, its source range also includes the prefix of the next line. Deleting the break in `> a` and `> b` then gives `> a b`, not `> a> b`.

### Worked example

Take the source `a **b** c`. It's 9 UTF-16 units long:

```text
source   a   ␠   *   *   b   *   *   ␠   c
offset 0   1   2   3   4   5   6   7   8   9
```

**Inactive.** The block shows `a b c`, and `b` has the `strong` style. The stars aren't displayed.

```text
display  a   ␠   b   ␠   c
offset 0   1   2   3   4   5
```

| Piece | Source | Display |
|---|---|---|
| `a ` | `0..<2` | `0..<2` |
| `b` | `4..<5` | `2..<3` |
| ` c` | `7..<9` | `3..<5` |

The strong element has source `2..<7`, content `4..<5`, and display `2..<3`.

| Question | Answer | Why |
|---|---|---|
| `source(forDisplay: 2)` | 4 | The display `b` starts the `b` piece, at source 4. |
| `display(forSource: 3)` | 2 | Source 3 is inside `**`, which isn't shown. It maps to where the text continues, the `b`. |
| `display(forSource: 6)` | 3 | Inside the closing `**`. It maps to the space after `b`. |
| `sourceRange(forDisplay: 2..<3)` | `2..<7` | `b` is fully selected, so its stars come with it. Copying `b` gives `**b**`. |
| `sourceRanges(forDisplay: 2..<3)` | `[2..<7]` | Deleting `b` removes `**b**`. No stray stars are left. |

If only part of an element is selected, its symbols stay. In `a **bc** d`, deleting the display `a b` deletes the source ranges `0..<2` and `4..<5`. The opening `**` stays, and the result is `**c** d`.

**Active.** When you click the block, it shows its source: `a **b** c`. The stars have the `symbol` style, which the theme draws dimmed, and `b` keeps `strong`. The map is one copied piece, `0..<9` to `0..<9`, so every offset maps to itself.

### Images in text

In an inactive block, an image inside text shows as one U+FFFC object character. This holds for a markdown image, such as `![Logo](logo.png)`, and for an HTML `<img>` tag, such as `Text <img src="logo.png" width="40"> more`.

- The character is one replaced piece in the position map, and its source is the whole image syntax. Selecting, copying, or deleting the character takes the whole `![…](…)` or `<img …>` source. Typing next to it never splits the syntax.
- A markdown image gets the run style `image(source:alt:)`. An `<img>` tag gets `htmlImage(HTMLImage)`, which also keeps the `width` and `height` attributes. `HTMLImage(tag:)` reads the tag with `HTMLImages`, the same parser that finds HTML blocks of only images.
- A tag without `src`, and all other inline HTML such as `<b>` or `<kbd>`, still shows as source with the `symbol` style. `<br>` is still a line break.
- In the active block, both kinds of image show their source.

The page draws both kinds as an `InlineImage` attachment, with the same [loading rules](#blockcontent) as block images, the alt text for VoiceOver, and the alt text for find. The size of an `<img>` tag works as in an HTML block, in pixels or as a share of the column width, up to the theme's `htmlSizeLimit`. Next to text, an image is at most the theme's `inlineHeightShare` times the line height.

## PageModel

`PageModel` owns the source and the rendered blocks. It runs on the main actor.

| Member | Job |
|---|---|
| `source`, `blocks`, `activeIndex`, `cursor` | The current state. While a large file loads, `source` is the loaded part only. |
| `init(opening:)`, `reopen(_:)` | Open or reread a file, in parts if it's large. See [Staged opening](#staged-opening). |
| `wholeSource`, `isLoading` | The whole file, including the part that isn't loaded yet, and whether loading still runs. |
| `changes`, `forgetChanges()` | The tracked edit ranges since the file was read, and a reset after an outside change is read. See [Mixed line endings](#mixed-line-endings). |
| `activate(at:)` | Makes the block at a source offset active, or deactivates with `nil`. A blank position gets an empty paragraph block to type in. |
| `edits(replacing:_:with:)` | Turns a selection between two display positions, and the text that replaces it, into source edits and a cursor. |
| `apply(_:cursor:)` | Applies source edits. Returns the page changes and the inverse edits for undo. |
| `restore(_:cursor:)` | Applies inverse edits for undo and redo, without converting line endings. |
| `reparse(beforeAdopting:)` | Parses the whole source off the main actor and returns what changed. The closure runs after the parse and before the model takes the new blocks. |
| `markdown(from:to:)` | The markdown source of a selection, for copy. |
| `findText(_:)`, `replacements(of:with:)` | The text that find searches, and the source edits for replacing matches. See [Find and replace](#find-and-replace). |

### Apply and reparse

`apply` must be fast enough for every keystroke. It parses only a small region around the edit, from a block without containers above to one below, renders the changed blocks, and shifts the ranges of later blocks. Unchanged blocks are reused. It returns `PageChange` values: ranges of block indexes to replace, with the new blocks. A region is at most 64 KB. An edit inside a longer block, such as a 5,000-row table, takes another path. See [Large blocks](#large-blocks).

A step with more than 256 edits, such as Replace All, skips the work for each edit's region. It applies the text and parses the whole source once.

A region can be wrong when an edit reaches further than it looks, such as an unclosed code fence. So 50 ms after the last keystroke, the page calls `reparse`. It parses the whole source on a background task. If the source changed while it ran, the result is dropped. Otherwise it replaces only the blocks that differ, and every provisional block from a [splice](#large-blocks).

### Edit rules

`edits(replacing:_:with:)` decides what an edit across one or more blocks does to the source. It follows these rules:

1. **Blocks outside the selection keep their kind and text.** A paragraph stays a paragraph, and a list item stays in its list. An edit may change the whitespace, blank lines, and prefixes of a block that depended on a removed marker, because the meaning matters more than unchanged indentation.
1. **Deleting and then typing equals typing over.** Select text, press Delete, and type: you get the same blocks as when you type over the selection. People delete to retype.
1. **A fully selected first block keeps its marker or prefix.** This holds for list items, tasks, headings, quote paragraphs, and the first paragraph of a callout, also when the selection spans several blocks. Retyping a heading gives a heading.
1. **Deleting a whole paragraph, code block, table, HTML block, or front matter** leaves an empty line between its neighbors.
1. **Selecting every block and deleting empties the file.**
1. **Code, HTML, tables, rules, front matter, and link definitions don't join with text.** They keep their own syntax, and only the selected text goes. Removing a closing fence would turn the rest of the file into code.
1. **The fences of an active code block, and the `---` lines of active front matter, stay** when a selection crosses into another block.
1. **Blank lines are added where blocks would otherwise merge**, such as when you delete from the middle of a paragraph to the middle of a heading.
1. **An emptied list item keeps its line break** and drops only the blank lines below, so the next keystroke can't break a fence. The blank line stays above indented code, link definitions, setext headings, and rules, because their kind would change.
1. **Broken markdown isn't repaired.** Deleting the last word in `**a b**` leaves `**a **`. The edited block becomes active, so you see the source and can fix it. A silent repair would change text you didn't touch.

To apply these rules, `SelectionEditor` works in three steps:

1. It builds the plain edit, without touching other blocks.
1. It parses the affected region and compares the kind, text, and nesting of every block outside the selection with the state before the edit.
1. If a block changed, it tries repairs in a fixed order and takes the first that keeps every block intact: a blank line, keeping a `>`, pulling up text after an emptied marker, or moving blocks into or out of an item. If none works, it uses the plain edit.

It checks two states: the text after the deletion, and the text after typing a placeholder. That is how rule 2 holds.

### Insertion offset

When typed text replaces a selection inside one block, `insertionOffset(replacing:)` says where in the source the text goes:

1. **No selection.** The source offset of the cursor.
1. **The block's whole display text.** The start of the first deleted range.
1. **A selection that starts at the beginning of a line and ends on a line with a wider prefix**, such as a line deeper in a list. The deletion keeps that wider prefix, and the text goes right after it, so the text stays inside the list.
1. **Anything else.** The start of the first deleted range.

Rule 3 matters in code inside a list, where a blank line often has no indentation. Take this source:

````markdown
- ```
  a

  b
  ```
````

The inactive code shows `a`, an empty line, and `b`. Select the empty line's line break, display `2..<3`, and type `X`. `sourceRanges` deletes source `10..<11`, the blank line's `\n`, and keeps the two spaces before `b`. `insertionOffset` returns 13, after those spaces. The result is `  Xb`, still inside the list. Offset 10 would put `X` at the start of the line, outside the list, and end the code block.

## Staged opening

A large file opens in parts, so the first screen shows fast and you can type while the rest loads.

1. `PageModel(opening:)` opens a file of up to 256 KB whole. A larger file shows its start, about 24 to 48 KB that ends at a block boundary. The rest waits in an `Unloaded` value.
1. The rest is parsed off the main actor in chunks of about 256 KB. Each chunk ends at a block boundary, and parsing stops when the task is cancelled. The next chunk is parsed while the current one is shown.
1. `PageTextView.startLoading()` appends each chunk in parts of at most 400 blocks or 24 KB, through `AttributedPage.appendLoaded(_:)`, and yields between parts. It waits while an input method is composing text.
1. Link definitions later in the file cause one reparse at the end. Tables are refreshed once, after loading.

You can edit, undo, and save while a file loads. Saving writes `wholeSource`, so the saved file is always complete. Actions that need the whole file, such as Select All, Copy or Cut to the end, and every find action, first call `loadRest()`, which loads the rest at once.

Revert to Saved goes through `PageTextView.replaceSource(with:)`. It stops loading and restyling, calls `PageModel.reopen(_:)` to return to the staged state, rebuilds the storage once, clears undo, and starts loading again. A reread is as fast as a fresh open. A change made by another app usually takes a shorter path. See [Live files](#live-files).

## Live files

When another app changes an open file, Lefteye updates the page in place, keeps the scroll position, and marks what changed.

### Detection

`MarkdownDocument` is an `NSFilePresenter`, through `NSDocument`. It overrides `presentedItemDidChange()`, which macOS calls for coordinated writes and for plain writes, including an atomic replace: `vim`, VS Code, `git checkout`, `mv`, and `echo >>`.

1. The call arrives on a background queue. The document moves to the main actor.
1. **Unsaved edits.** If the document has unsaved or unautosaved changes, it calls `super`, so `NSDocument` keeps its standard conflict handling: it asks which version to keep when it saves. Lefteye never drops your edits.
1. **No unsaved edits.** The document waits 200 ms, and each new call restarts the wait, so a burst of writes reloads once. Then it reads the file with an `NSFileCoordinator` and gets its modification date.
1. If the file is gone, or isn't text anymore, the page stays as it is. Otherwise the document keeps the new `SourceText`, so a save keeps the new encoding and line endings, and sets `fileModificationDate`, so the next save doesn't report a conflict.
1. While an input method is composing text, or while the undo manager has an open group, the reload waits. An open group can hold an edit that `NSDocument` hasn't counted yet.

`NSDocument` itself reverts on some coordinated writes, and that path clears undo. Lefteye doesn't call `super` for a document without unsaved edits, so every reload takes the path below.

A rename or a move to the Trash goes through `NSDocument`'s `presentedItemDidMove(to:)`, which updates the window title. A deleted file leaves the page as it is. The next edit autosaves it again at the same path.

### The source diff

`SourceDifference` in `LefteyeCore` compares the old and new source, both with `\n` line endings, by line:

1. It skips the common start and end, by bytes, and moves both cut points to line starts.
1. It gives each line in the middle a number, so equal lines compare as equal numbers, and runs the standard library's Myers diff on the numbers.
1. It returns hunks, with an old and a new UTF-16 range each, and the matching `SourceEdit` values. A moved block is a removal and an insertion.

The diff is a **rewrite** when more than half of the text changed, or when the middle is too costly to compare: its line count times the changed lines is over 100 million. In a Debug build, a 60,000-line file compares in under a millisecond with one changed line, and in under a second with 52 changes spread through it.

### Applying the change

`PageTextView.showChangedFile(_:)` does one of three things:

| Result | When | What happens |
|---|---|---|
| `unchanged` | The text is the same, for example after Lefteye's own save | Nothing. |
| `rebuilt` | A rewrite, or the file is still loading | `replaceSource(with:)`, as in [Staged opening](#staged-opening). |
| `inPlace` | Everything else | The steps below. |

1. It applies the hunks' edits as one step through `PageModel.apply`, the same path as Replace All. Unchanged blocks are reused. Then `AttributedPage.apply` writes only the changed blocks, and a reparse follows 50 ms later.
1. **Scroll position.** Before the change, it finds the line at the top of the window as a `TopAnchor` and converts it to a source offset. After the change, it moves that offset through the diff and scrolls the same line back to the same place. If the top block changed, the window keeps the start of its new text there.
1. **Cursor.** If the selection is in a block that didn't change, it moves with its text, and an active block stays active. Otherwise the caret goes to the start of the changed text, and no block is active.
1. **Undo.** The outside change is one undo step with `activates` off, so your earlier undo steps stay valid. The **Edit** menu shows it as **Undo Change from Another App**. The first Undo reverts the outside change and makes the document edited.
1. **Change count.** `NSDocument` counts each closed top-level undo group as a change, sometimes at once and sometimes later, through a deferred notification. So the document registers the step with `groupsByEvent` off, which gives the step its own top-level group, never shared with an edit of yours. Then `MarkdownDocument.updateChangeCount(_:)` turns the next `.changeDone` into `.changeCleared` only if the group on top of the undo stack at that moment is the outside change. An edit of yours registers its own group first, so it's on top when `NSDocument` counts it, and the document stays edited. If the count for the outside change never arrives, nothing else is cleared.
1. **Marks.** `SourceDifference.marks(in:)` returns `ChangeMark` values in source offsets: `changed` for the blocks a hunk touches, and `removed` at the start of the block after a hunk that removed text and touches no block. Blank lines get no mark.
1. **VoiceOver.** The page posts an announcement: "The file changed in another app."

### Change marks

The text view draws the marks in `drawBackground(in:)`, in the left margin, from the theme's `changes` section and its `changeMark` and `removalMark` colors. A bar runs from the first to the last text line of each changed fragment. A dot sits halfway between the block above and the block below.

The marks show for `holdTime` seconds, then fade out over `fadeTime` seconds through a display link, which redraws only the margin. Any edit removes them at once, because their offsets would no longer match the source. A new outside change replaces them.

## Find and replace

`PageFinder` is the page's `NSTextFinderClient`. The system find bar searches the text from `PageModel.findText(_:)`, one string for each block, joined with line breaks:

- Each block gives its text as it reads when it isn't active. So `bold` finds `**bold**` in the active block too.
- A table gives its source. Front matter gives its lines between the `---` lines. An image, including an [image in text](#images-in-text), gives its alt text.
- If the text you see has no match, find searches the markdown source instead. **Search Markdown Source** in the Find menu always searches the source.

Replacing a match works like selecting the match's text on the page and typing the replacement. `PageModel.replacements(of:with:)` turns every match into source edits through `SelectionEditor`, so the [edit rules](#edit-rules) apply. One rule is added: if the replacement isn't empty and the match covers the whole text of one or more inline elements, the replacement goes inside the innermost element. Replacing `bold` in `**bold**` with `big` gives `**big**`, and a link keeps its address. An empty replacement removes the element.

Replace All applies every edit in one `perform`, so it's one undo step. If the edits of two matches overlap, those matches are applied one at a time, from the end of the file to the start, in the same undo group.

## The page in TextKit 2

`LefteyeUI` draws the whole document in one `NSTextView` that uses TextKit 2. One text view keeps selection, find, and undo working across blocks. Never call `NSTextView.layoutManager`: it switches the view to TextKit 1 for good.

### AttributedPage

`AttributedPage` builds the text storage from the model's rendered blocks:

- It joins the blocks' display text with `\n`, so each block is one paragraph in TextKit.
- It styles each run from the `Theme`: fonts, sizes, colors, and spacing. A hard line break inside a paragraph is U+2028, so it doesn't start a new paragraph.
- `apply(_:around:)` replaces only the blocks in a `PageChange`, and changes only the characters and attributes that differ. Neighbors whose spacing depends on the changed block get new attributes too.
- `sourceOffset(at:)` and `location(ofSource:)` map between storage locations and source offsets, through the blocks' position maps.

### Fragments

Each paragraph is laid out by a `BlockFragment`, a subclass of `NSTextLayoutFragment`. It sets margins and hanging indents, and draws what TextKit can't: list markers, checkboxes, quote bars, callout panels and icons, code fills, rules, underlines, and strikethrough. Symbols of the active block hang in the margin, so the text doesn't move when you click.

A fragment draws in two passes. Fills go in the background pass, under the selection highlight. Text and pictures go above it. TextKit 2 would otherwise hide the selection under an opaque fill.

### BlockContent

Tables, front matter, block images, and a few other blocks aren't drawn as text. Each is one U+FFFC object character with a `BlockAttachment`. The attachment gives TextKit the block's exact height for the current column width, so the scroll bar is right before you scroll there.

The content itself conforms to `BlockContent`:

| Type | Draws |
|---|---|
| `TableContent` | Tables. Columns are sized by their content. A table too wide for the column scrolls sideways in its own `WideTableView`. The page never gets wider. |
| `FrontMatterContent` | Simple `key: value` front matter as a row, stack, or grid. Other front matter shows as code, through `CodeContent`. |
| `ImageContent` | Block images at their natural size, at most the column width, with the alt text below. |
| `HTMLLinesContent` | HTML blocks that hold only images, such as a centered logo and badges at the top of a README. Other HTML shows as code. |
| `UnwrappedCode` | Code blocks when **Wrap long code lines** is off. Long lines scroll sideways inside the block. |

`BlockContent` reports its height for a width, draws its background and foreground, maps a point to a source offset for clicks, and reports image clicks. The fragment draws the content, so a 5,000-row table draws only the rows on screen. `prepareForPaper(pageHeight:)` changes how the content draws on paper. See [Printing](#printing).

An image inside text isn't block content. It's an `InlineImage` attachment. See [Images in text](#images-in-text).

Images decode off the main thread at display size, except while the page prints. A web image loads only after you click it, or when you open the file if **Load images from the web** is set to **Always**. All windows share one ephemeral `URLSession`, `WebImageLoader.shared`, with no cookies, no cache, and an empty `Accept-Language` header. Each page's `ImageStore` keeps its downloads in a temporary folder and removes it when the page closes.

### Large pages

TextKit 2 caches a text paragraph for every paragraph it has laid out, and each edit walks the cached paragraphs after it. After you scroll through a large file, a keystroke would get slow. So for pages over 120,000 characters, the page drops layout far from the viewport:

- `DistantLayout` tracks the laid-out text as an `IndexSet`. When more than 40,000 tracked characters lie outside a window of 20,000 characters on each side of the viewport, the page drops the cached text outside that window. A drop also runs before an edit when needed.
- While a file loads, the page drops cached text below the viewport every 400,000 loaded characters, and everything outside the viewport once loading ends.
- A drop calls `NSTextContentStorage.processEditing(for:edited:range:changeInLength:invalidatedRange:)` directly. Marking the attributes as edited through the text storage would make TextKit fix megabytes of attributes again. The block at the top of the viewport stays in place.

For these pages, the scroll bar uses TextKit's height estimate. Smaller pages are laid out completely, so their scroll bar is exact.

A change of theme, text size, page width, or code wrapping restyles a large page in parts. The visible blocks are restyled first. A background task restyles the rest in parts of at most 400 blocks or 8 KB, and yields between parts. `PageTextView.keepingTopLine(_:)` keeps the line at the top of the window in place.

### Large blocks

[Large pages](#large-pages) covers files with many blocks. This section covers one big block.

A block of 64 KB or more, such as a 5,000-row table, a 20,000-line code block, or a 500 KB paragraph, is a large block. Rendering it again on every keystroke takes tens to hundreds of milliseconds, and TextKit 2 lays out a whole paragraph after each edit. The region around an edit in a large block is longer than 64 KB, so `apply` can't use it. Instead, an edit inside the active large block takes a shorter path:

1. `Page.apply` splices the rendered block instead of rendering it again. `RenderedBlock.spliced(_:with:removed:)` puts the new source into the displayed text, shifts the runs after the edit, and keeps the map one to one. It returns a `BlockSplice`: the display range that changed, before and after the edit. The `PageChange` carries it.
1. `AttributedPage.apply` replaces only the text in that range. `BlockWriter.write(_:in:endsWithNewline:paragraphsAround:)` writes only the paragraphs around it, and only attributes that differ reach the storage.

`spliced` takes an edit when the result can't change the block's lines:

| Block | Edits it splices |
|---|---|
| Fenced code block or table, outside lists and quotes | Any edit between the first and last line, including new lines |
| Anything else | An edit without line breaks, after the line's prefix and before any trailing spaces or backslash |

Other edits take the usual path. If the block keeps its kind, `Page` still finds a `BlockSplice` by comparing the old and new render, so the page restyles only the paragraphs that changed.

For code and tables, a splice gives the same block as a full render. In a paragraph or heading, an inline style can depend on text far from the edit, such as a backtick that opens code. So a spliced paragraph keeps its runs, typed text takes the style around it, and the block is marked provisional. The reparse never reuses a provisional block, so 50 ms after the last keystroke the paragraph is rendered again and the styles are exact. The map is exact all the time, because an active block shows its source.

#### Long lines

In an active large block, a line longer than 512 characters is shown as several TextKit paragraphs, so an edit lays out about 1 KB instead of the whole line. `LongLines` replaces some spaces in the displayed text with line breaks. The source keeps the spaces, and the map stays one to one, because both characters are one UTF-16 unit long.

A break goes at the first space at least 512 characters after the previous break where a hash of the 8 characters before it matches, or at the first space after 2,048 characters. Each break depends only on the text since the previous one, so an edit moves only the breaks near it. `spliced` computes breaks again from the last break before the edit, until a break matches an old one.

The cost: while you edit a large block, its long lines end early every 512 to 2,048 characters. A line without spaces isn't broken.

These cases are still slow:

- Clicking into a large block renders it whole: about 30 ms for a 5,000-row table, 70 ms for a 20,000-line code block, and 500 ms for a 500 KB paragraph.
- Return in a large paragraph splits it, which renders it again: about 85 ms for 500 KB.
- An inactive long paragraph is rendered whole and laid out as one TextKit paragraph. A page with a 500 KB paragraph on its first screen takes about 1.5 s to show.

### Closing a page

When a window closes, `PageViewController.close()` stops loading, restyling, and the pending reparse. It removes the layout manager from the content storage, because `NSTextParagraph` keeps a strong reference to the content storage and would keep the whole page in memory. It also closes the `ImageStore`, which cancels downloads and removes the download folder.

## How a keystroke flows

Say block 3 is active and you type `x`.

1. `NSTextView` asks `PageTextView.shouldChangeText(in:replacementString:)`.
1. The edit is inside the active block and maps straight to the source, so the text view inserts `x` itself. This keeps input methods, such as Japanese input, working.
1. `AttributedPage.recordEdit(inStorage:replacementLength:)` notes the change in the storage.
1. `PageModel.apply` gets the matching `SourceEdit`. It re-parses the region, renders block 3 again, and returns the page changes and the inverse edit. In a [large block](#large-blocks), it splices the rendered block instead.
1. `AttributedPage.apply(_:around:)` updates the characters and attributes that differ, such as a new `symbol` run when you finish typing `**`. For a spliced block, it writes only the changed range and the paragraphs around it.
1. The inverse edit goes to the document's undo manager. Typing without a pause is one undo step.
1. 50 ms after the last keystroke, `PageModel.reparse` checks the whole file, and a spliced paragraph gets its exact styles. It never runs while an input method is composing text.
1. The document autosaves through `SourceText.encode`.

Every other edit takes a different path at step 2. Typing over a selection that spans blocks, Delete, paste, cut, and drop all go through `PageTextView.perform`. It calls `PageModel.edits(replacing:_:with:)` to get source edits under the [edit rules](#edit-rules), applies them with `PageModel.apply`, updates the page, and selects the new source range.

Clicks follow the same idea. A click activates the block at the clicked character, and the block's top stays where it was within a point. The block renders whole when it becomes active, which is slow for a [large block](#large-blocks). Escape deactivates it. Command-click opens a link.

## Opening links

The storage keeps a link's destination in a custom attribute, `.linkDestination`, not in `.link`. So `NSTextView` never opens a link by itself, and link and data detection are off. Command-click and the VoiceOver press action both call `PageTextView.openLink(destination:)`, which sorts the destination with `LinkTarget`. Anything not on this allow-list does nothing:

| Destination | Result |
|---|---|
| `http` or `https` with a host and no user name or password, and `mailto` | Opens in the default browser or mail app. |
| A local markdown or plain-text file | Opens in Lefteye. |
| Another local file | Opens in its default app, if its type is known, it has no executable bit, and it isn't an app, executable, script, disk image, alias, internet location, installer package, configuration profile, shortcut, or another type that can run code. |

Relative paths resolve against the document's folder, with `%` escapes decoded and the `#fragment` dropped. A `file:` URL needs no host or `localhost`. Symbolic links are resolved first, and the target must be a regular file, so folders do nothing.

## VoiceOver

The page stays one `NSTextView`, which VoiceOver reads as a text area. `PageAccessibility` adds what the page draws:

- Attributes on the text: list prefixes with index and level, the type of each callout, and custom text for headings, code, and quotes.
- Child elements in reading order for checkboxes, links, tables, images, and front matter. A checkbox press toggles the task as one undo step. A link press opens the link like Command-click.
- Custom rotors for headings, links, tables, and images.

`NSTextView` answers the old `accessibilityAttributeValue:` entry points itself, so `PageTextView` overrides both the old and the new entry points for children and attributed strings. With VoiceOver on, the arrow keys move the caret in reading mode instead of scrolling.

## Printing

**File > Print** prints the rendered page, not the markdown. `MarkdownDocument.printOperation(withSettings:)` builds a `PagePrintView`: an off-screen view with its own `AttributedPage` and `NSTextLayoutManager`. A `PageMedium` sets how it draws. Printing uses `.paper`. [Quick Look](#quick-look) uses `.screen`. The window's text view isn't printed, so the caret, the selection, find highlights, and the symbols of the active block never show.

- **Whole document.** The print view reads `PageModel.wholeSource`, including the part of a large file that's still loading, and lays out all of it. [Large pages](#large-pages) rules don't apply.
- **Look.** It uses the window's theme in its light appearance, at the smallest text size (75%). It doesn't fill the page color, so the paper stays white and the text is dark in every theme and in Dark Mode.
- **Width.** The column is the printable width of the paper, less the theme's `narrowMargin` on each side, or the `gutter` if that's smaller. The scale in Page Setup changes that width.
- **Page breaks.** A page ends at the last allowed place that fits: the top of a block, a line in a text block, a table row after the first data row, or a row of HTML images. A page never breaks right after a heading. In a paragraph of three or more lines, a page never leaves the first or the last line alone. If no allowed place fits, the page ends at the last line that fits, and only then at the page height.
- **Blocks on paper.** Before layout, the print view calls `BlockContent.prepareForPaper(pageHeight:)` on every block object, and sets the page height on every inline image:
  - A table too wide for the column is scaled down to fit, border included, because paper can't scroll sideways.
  - An image taller than a page is scaled down to fit one page, caption included.
  - A web image that isn't loaded prints only its alt text, in the caption style. Without alt text, it prints nothing.
- **Images.** The print view shares the window's `ImageStore`, so downloaded web images print. While the view draws, `ImageStore.printing(atScale:_:)` decodes images at once, at 4 pixels per point, instead of in the background. This covers [images in text](#images-in-text) too.

Two things are still cut at the page height, because they have no allowed break inside: a table row taller than a page, and front matter taller than a page.

## Quick Look

When you press Space on a markdown file in Finder, Quick Look shows the typeset page. The `LefteyeQuickLook` target is a view-based Quick Look preview extension. The app carries it in `Lefteye.app/Contents/PlugIns`.

- **File types.** `QLSupportedContentTypes` lists only `net.daringfireball.markdown`. It doesn't list `public.plain-text`, so macOS keeps its own preview for other text files, such as source code.
- **One renderer.** `PreviewViewController` adds a `PagePreviewView`, the public entry point in `LefteyeUI`. It holds a `PagePrintView` in a scroll view, with the `.screen` medium. Compared with `.paper`, the screen medium uses the medium text size, the window margins from `PageMargins(width:theme:)`, and the theme's top and bottom insets. It fills the page color and has no appearance of its own, so the preview follows light and dark mode.
- **Read-only.** The preview has no text view, caret, or editing. It lays out the whole preview text at the window width, and again when the width changes.
- **Theme.** `PreviewSettings` reads the `theme` key from the app's preferences. The extension is sandboxed, so its entitlements hold a read-only temporary exception for the app's preference domain, `com.lefteye.Lefteye`. Unlike an app group, this works with ad hoc signing. The domain is the extension's bundle identifier without its last part. If the key is missing or names an unknown theme, the preview uses Plain. It ignores text size, page width, and the app's **Light** or **Dark** choice.
- **Images.** The preview's `ImageStore` has no folder and uses `OfflineImageLoader`, which always fails. The extension also has no network entitlement. A web image never loads and shows only its alt text, as on paper. A local image shows the missing-image panel with its alt text and path, because the sandbox can't read files next to the previewed file. A `data:` image shows.
- **Large files.** `PreviewText` reads at most 256 KB of the file and shows at most 64 K UTF-16 units. A longer text ends at the start of the last top-level block in the second half of that limit, or else at the start of a line. If that leaves a code fence open, `PreviewText` closes it. A note at the end says the preview shows only the start of the file. A 5 MB file previews in about half a second in a Debug build.
- **Signing.** `scripts/release.sh` signs the app with `--deep`, which drops the extension's entitlements. So it signs the extension again with the entitlements that Xcode gave it. Without the sandbox entitlement, macOS doesn't load the extension.

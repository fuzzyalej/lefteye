# Themes

This article explains how Lefteye's built-in themes are defined, the rules every theme must pass, and how to check a theme before you send a change.

Lefteye has 8 built-in themes. Users pick one in Settings, but they can't add their own. To change a theme or add one, edit `themes.json` and send a pull request.

## Where themes live

All values are in [`Package/Sources/LefteyeUI/Resources/themes.json`](../Package/Sources/LefteyeUI/Resources/themes.json). The `Theme` type decodes this file. Drawing code reads every font, size, spacing value, and color from `Theme`, so the file is the only place to change how a page looks.

Every key is required. A missing or misspelled key stops decoding, and the tests fail.

## File structure

The file has these top-level keys:

| Key | Content |
|---|---|
| `version` | The file format version. |
| `pageWidths` | Multipliers of `layout.columnWidth` for the **Page width** setting: `narrow`, `medium`, and `wide`. |
| `definitions` | Plain-language rules for how the values are used. Read these before you change a value. |
| `fonts` | Font families, by key. Each entry has the family name, the font file, and `hasItalic`. |
| `themes` | The themes, in the order Settings shows them. |

### Units

- Sizes are in points, at text size **Medium** and page width **Medium**. The **Text size** and **Page width** settings scale them.
- Weights use the CSS scale: 300 light, 400 regular, 500 medium, 600 semibold, 700 bold.
- Tracking is points added after each character.
- A color value such as `"heading"` is a key in the theme's `colors.light` and `colors.dark`.

## Theme sections

Each theme has an `id`, a `name`, a `number`, and a one-sentence `purpose`. The other sections control these parts of the page:

| Section | What it controls |
|---|---|
| `fonts` | Which entries of the top-level `fonts` table to use for `body`, `heading`, `code`, and `label` text. |
| `layout` | Column width, gutter, top and bottom inset, gaps between blocks, body indent, first-line indent, and the margin in narrow windows and on paper. |
| `body`, `strong`, `emphasis`, `strike`, `link` | Paragraph text and inline styles. `emphasis` can use the italic face, a slant, or an underline. |
| `inlineCode` | Size, fill, padding, and corner radius of code inside a line. |
| `headings` | One entry for each level from 1 to 6: font, size, weight, color, space, underline, rules, fill, and whether the heading hangs in the margin. |
| `list`, `checkbox` | Indent, gaps, bullet shapes for each level, and the checkbox shape and mark. |
| `quote`, `callout` | Quote bar and fill. Callout layout (`above`, `runIn`, `side`, `frame`, or `margin`), padding, lines, and icons. |
| `code` | Code block size, fill, padding, lines, language label, wrap indent, and tab width. |
| `table` | Text, header, stripes, lines, padding, and how columns share the width. |
| `image` | Corner radius, outline, alt text, size limits, and dimming in dark mode. |
| `frontMatter` | Layout of the properties at the top of a file: `row`, `stack`, or `grid`. |
| `rule` | Shape and size of a horizontal rule: a line or dots. |
| `editing` | How markdown symbols look in the block you edit, and the caret width. |
| `changes` | The marks that show what another app changed in an open file: the bar's width, corner radius, and distance from the text, the size of the dot for removed blocks, and how long the marks show (`holdTime`) and fade (`fadeTime`), in seconds. |
| `window` | The line under the title bar, and the smallest page size. |
| `colors` | Two sets, `light` and `dark`, with the same keys. `callouts` holds the title, line, fill, and text color of each callout type. `changeMark` and `removalMark` color the change marks. |

The `definitions` section explains each key in detail, such as how space between two blocks is chosen and how right-to-left text mirrors the page.

## Rules a theme must pass

The tests in `Package/Tests/LefteyeUITests/ThemeTests.swift` check every theme:

- **Contrast.** Text has at least 4.5:1 contrast with its background, in light and in dark. This covers body text, secondary text, links, symbols, list markers, headings, code text and code symbols on the code fill, inline code, quotes, table headers and stripes, heading fills, and the title, text, and links of every callout type.
- **Change marks.** `changeMark` and `removalMark` have at least 3:1 contrast with the page, in light and in dark. The bar and its offset fit in `layout.narrowMargin`.
- **Fonts.** Every font family comes from `/System/Library/Fonts` or `/System/Library/Fonts/Supplemental`, so it exists on a clean install of macOS 15. Don't use fonts that macOS downloads on demand.
- **Light and dark.** Every theme has both versions. The dark page is darker than the light page, and the dark text is lighter than the light text.
- **Unique names.** IDs and names are unique, and `Theme.all` follows the order of the file.

`ThemeSwitchTests.swift` also checks that switching to a theme looks exactly like opening a file in that theme.

## How a theme prints

**File** > **Print** uses the window's theme, with these changes:

- **Light colors.** The page prints in the theme's `colors.light`, also in Dark Mode.
- **Smallest text size.** Sizes are scaled to 75%, whatever the user's text size and zoom.
- **Paper width.** The **Page width** setting doesn't apply. The column is the printable width of the paper, less `layout.narrowMargin` on each side.
- **White paper.** The page color isn't printed. Other fills, such as code, callout, heading, and table fills, are printed.

So a theme's light colors must also read well on white. To check, open a file in the theme and choose **File** > **Print**, then look at the preview.

## Check a theme

1. Run the theme tests:

   ```sh
   swift test --package-path Package --no-parallel --filter Theme
   ```

1. Draw a page in the theme with `page-snapshot`. It writes a light and a dark PNG at two pixels per point, without opening a window:

   ```sh
   swift run --package-path Package page-snapshot Package/Tests/LefteyeUITests/Fixtures/search-move.md /tmp/lefteye-shots --theme lamp
   ```

   This writes `search-move-light.png` and `search-move-dark.png` to `/tmp/lefteye-shots`. The fixture uses most block types: headings, lists, tasks, a table, code, callouts, an image, and front matter.

1. To see the symbols of a block you're editing, add `--active` with text from that block. The file names are the same, so write to another folder:

   ```sh
   swift run --package-path Package page-snapshot Package/Tests/LefteyeUITests/Fixtures/search-move.md /tmp/lefteye-shots-active --theme lamp --active "Typesense"
   ```

1. Open the PNG files and compare them with the same page in other themes. Check both light and dark.

`page-snapshot` accepts these options:

| Option | Effect |
|---|---|
| `--theme <id>` | Draws the page in this theme. The default is `plain`. |
| `--active <text>` | Opens the block that contains the first match of the text for editing. |
| `--width <points>` | Sets the window width. The default fits the full column. |

## Add a theme

1. Copy an existing theme in `themes.json` and give it a new `id`, `name`, `number`, and `purpose`.
1. Change its values. Make it differ in typefaces, spacing, and headings, not only in color.
1. Add the new name to the expected list in `ThemeTests.allThemesAreInOrder`.
1. Run the theme tests and draw snapshots in light and dark, as described in [Check a theme](#check-a-theme).
1. In the pull request, show the snapshots and say who the theme is for.

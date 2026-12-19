import Foundation
import Testing

@testable import LefteyeCore

typealias Place = (block: Int, offset: Int)

@MainActor private func edit(
    _ source: String, _ start: Place, _ end: Place, _ text: String, active: Int? = nil
) -> (source: String, cursor: Int) {
    let model = PageModel(source: source)
    _ = model.activate(at: active)
    let result = model.edits(
        replacing: DisplayPosition(block: start.block, offset: start.offset), DisplayPosition(block: end.block, offset: end.offset), with: text)
    _ = model.apply(result.edits, cursor: result.cursor)
    return (model.source, result.cursor)
}

@MainActor @Suite struct SelectionInOneBlockTests {
    @Test(arguments: [
        ("a **b** c", 2, 2, "x", "a **xb** c", 5),
        ("a **bc** d", 0, 3, "X", "X**c** d", 1),
        ("a **b** c", 2, 3, "", "a  c", 2),
        ("a **b** c", 3, 2, "", "a  c", 2),
        ("a b", 1, 99, "", "a", 1),
        ("- a", 1, 1, "\r\n", "- a\n", 4),
        ("", 0, 0, "x", "x", 1),
    ])
    func replacesTheSelection(source: String, start: Int, end: Int, text: String, expected: String, cursor: Int) {
        let result = edit(source, (0, start), (0, end), text)
        #expect(result.source == expected)
        #expect(result.cursor == cursor)
    }

    @Test(arguments: [
        ("## Hi", 0, "## X"), ("## Hi ##", 0, "## X ##"), ("Hi\n===", 0, "X\n==="), ("- a", 0, "- X"), ("- [ ] a", 0, "- [ ] X"),
        ("- **a**", 0, "- X"), ("- ## a", 0, "- ## X"), ("- a\n  b", 0, "- X"), ("> - a", 0, "> - X"), ("- a\n\n  b", 1, "- a\n\n  X"), ("> a", 0, "> X"),
        ("3. a\n4. b", 1, "3. a\n4. X"), ("a", 0, "X"), ("- ![a](b)", 0, "- X"), ("- ***", 0, "- X"), ("> [!TIP]\n> a", 0, "> [!TIP]\n> X"),
    ])
    func typingOverAWholeBlockKeepsItsMarker(source: String, block: Int, expected: String) {
        #expect(edit(source, (block, 0), (block, 99), "X").source == expected)
    }

    @Test(arguments: [
        ("> a", 0, "> ", 2), ("> [!NOTE]\n> a\n>\n> b", 0, "> [!NOTE]\n> \n>\n> b", 12), ("- a\n\n  b", 1, "- a\n\n  ", 7), ("> a\n>\n> b\n>\n> c", 2, "> a\n>\n> \n>\n> c", 8),
        ("```\na\n```", 0, "", 0), ("a\n\n---\n\nb", 1, "a\n\n\n\nb", 3), ("a\n\nb", 1, "a\n\n", 3), ("a\n\n```\nb\n```\nc", 1, "a\n\n\n\nc", 3),
        ("a\n***\nb", 1, "a\n\n\n\nb", 3), ("---\na: b\n---\nc", 0, "\n\nc", 0), ("a\n\n| b |\n|---|\n\nc", 1, "a\n\n\n\nc", 3),
    ])
    func deletingAnotherWholeBlockLeavesAPlaceToType(source: String, block: Int, expected: String, cursor: Int) {
        let result = edit(source, (block, 0), (block, 99), "")
        #expect(result.source == expected)
        #expect(result.cursor == cursor)
    }

    @Test(arguments: [
        ("## Hi", 0, "## ", 3), ("## Hi ##\n\na", 0, "## \n\na", 3), ("Hi\n===\n\na", 0, "# \n\na", 2), ("> Hi\n> ---", 0, "> ## ", 5),
        ("- a", 0, "- ", 2), ("- a\n- b\n- c", 1, "- a\n- \n- c", 6), ("- a\n  b\n- c", 0, "- \n- c", 2), ("- **a**", 0, "- ", 2),
        ("3. a\n4. b", 1, "3. a\n4. ", 8), ("- [x] a", 0, "- [x] ", 6), ("- ## a", 0, "- ## ", 5), ("> - a\n> - b", 0, "> - \n> - b", 4),
        ("- ```\n  a\n  ```\n- b", 0, "- \n- b", 2), ("-\n  a\n- b", 0, "- \n- b", 2), ("a\n- b", 1, "a\n\n- ", 5), ("- a\n  - b\n  - c", 1, "- a\n\n  - \n  - c", 9),
    ])
    func deletingAWholeItemOrHeadingKeepsItsMarker(source: String, block: Int, expected: String, cursor: Int) {
        let result = edit(source, (block, 0), (block, 99), "")
        #expect(result.source == expected)
        #expect(result.cursor == cursor)
    }

    @Test(arguments: [
        ("- ```\n  a\n\n  b\n  ```", 2, 2, "x", "- ```\n  a\n  x\n  b\n  ```", 13),
        ("- ```\n  a\n\n  b\n  ```", 2, 2, "x\ny", "- ```\n  a\n  x\n  y\n  b\n  ```", 17),
        ("- ```\n  a\n\n  b\n  ```", 1, 1, "\n\nx", "- ```\n  a\n\n  x\n\n  b\n  ```", 14),
        ("- ```\n  a\n  ```", 1, 1, "\n", "- ```\n  a\n  \n  ```", 12),
        ("- ```\n  a\n\n  b\n  ```", 1, 2, "", "- ```\n  a\n  b\n  ```", 9),
        ("- ```\n  a\n\n\n  ```", 2, 3, "", "- ```\n  a\n  \n  ```", 12),
        ("- ```\n\n  ```", 0, 0, "x", "- ```\n  x\n  ```", 9),
        ("- ```\n\ta\n\tb\n  ```", 0, 0, "x", "- ```\n  x\ta\n\tb\n  ```", 9),
        ("- ```\n\ta\n\tb\n  ```", 0, 1, "", "- ```\n  a\n\tb\n  ```", 8),
        ("- ```\n\ta\n\tb\n  ```", 1, 1, "x", "- ```\n\txa\n\tb\n  ```", 8),
        ("1. ```\n    b\n\te f\n   ```", 3, 5, "", "1. ```\n    b\n    f\n   ```", 16),
        ("> ```\n> a\n> ```", 1, 1, "\nb", "> ```\n> a\n> b\n> ```", 13),
        ("> ```\n>a\n> ```", 0, 0, " ", "> ```\n>  a\n> ```", 9),
        ("> ```\n>\n> b\n> ```", 0, 0, "x", "> ```\n>x\n> b\n> ```", 8),
        ("> - ```\n>   a\n>\n>   b\n>   ```", 2, 2, "x", "> - ```\n>   a\n>   x\n>   b\n>   ```", 19),
        ("- <div>\n  a\n  </div>", 7, 7, "\nb", "- <div>\n  a\n  b\n  </div>", 15),
        ("- a\n\n  ```\n  b\n\n  c\n  ```", 2, 2, "x", "- a\n\n  ```\n  b\n  x\n  c\n  ```", 18),
        ("- a\n\n      b\n\n      c", 2, 2, "x", "- a\n\n      b\n      x\n      c", 20),
        ("- [ ] a\n\n  ```\n  b\n  ```", 1, 1, "\nc", "- [ ] a\n\n  ```\n  b\n  c\n  ```", 22),
        ("```\na\n\nb\n```", 2, 2, "x\ny", "```\na\nx\ny\nb\n```", 9),
        ("    a\n\n    b", 2, 2, "x", "    a\n    x\n    b", 11),
    ])
    func codeAndHTMLLinesGetTheirPrefix(source: String, start: Int, end: Int, text: String, expected: String, cursor: Int) {
        let block = source.hasPrefix("- a\n\n") || source.hasPrefix("- [ ] a") ? 1 : 0
        let result = edit(source, (block, start), (block, end), text)
        #expect(result.source == expected)
        #expect(result.cursor == cursor)
        let model = PageModel(source: expected)
        #expect(model.blocks.count == PageModel(source: source).blocks.count)
    }

    @Test(arguments: [
        ("- ```\n  a\n\n  b\n  ```", 10, 10, "x", "- ```\n  a\n  x\n  b\n  ```", 13),
        ("- ```\n  a\n  b\n  ```", 10, 10, "x", "- ```\n  a\n  x  b\n  ```", 13),
        ("- ```\n  a\n  b\n  ```", 11, 12, "", "- ```\n  a\n b\n  ```", 11),
        ("- ```\n  a\n  b\n  ```", 10, 13, "", "- ```\n  a\n  \n  ```", 12),
        ("- ```\n  a\n  bc\n  ```", 6, 13, "", "- ```\n  c\n  ```", 8),
        ("- ```\n  a\n  b\n  ```", 9, 9, "\nx", "- ```\n  a\n  x\n  b\n  ```", 13),
        ("## Hi", 0, 5, "X", "X", 1),
        ("a **bc**", 2, 5, "", "a c**", 2),
    ])
    func activeBlocksShowTheirSource(source: String, start: Int, end: Int, text: String, expected: String, cursor: Int) {
        let result = edit(source, (0, start), (0, end), text, active: 0)
        #expect(result.source == expected)
        #expect(result.cursor == cursor)
    }
}

@MainActor @Suite struct SelectionAcrossBlocksTests {
    @Test(arguments: [
        ("Para one\n\n- item two", (0, 5), (1, 5), "", "Para two", 5),
        ("Para one\n\n- item two", (1, 5), (0, 5), "X", "Para Xtwo", 6),
        ("Para one\n\n- item two", (0, 0), (1, 5), "", "- two", 2),
        ("Para one\n\n- item two", (0, 0), (1, 5), "X", "- Xtwo", 3),
        ("Para one\n\n- item two", (0, 0), (1, 0), "", "- item two", 2),
        ("- one\n\n```\na\n```", (0, 0), (1, 0), "X", "- X\n\n```\na\n```", 3),
        (">\n> a", (0, 0), (1, 0), "", "> a", 2),
        ("Para one\n\n- item two", (0, 8), (1, 0), "", "Para oneitem two", 8),
        ("a b\n\nc\n\n- d\n- e f", (0, 2), (3, 2), "", "a f", 2),
        ("a b\n\n- c\n- d", (0, 2), (2, 1), "", "a ", 2),
        ("a b\n\n- c\n- d", (0, 0), (2, 1), "", "", 0),
        ("a b\n\n- c\n- d", (0, 0), (2, 1), "X", "X", 1),
        ("# T\n\na\n\n- b\n", (0, 0), (2, 1), "", "", 0),
        ("- a\n- b\n- c\n- d", (1, 0), (2, 1), "", "- a\n- \n- d", 6),
        ("- a\n- b\n- c\n- d", (1, 0), (2, 1), "X", "- a\n- X\n- d", 7),
        ("1. a\n\n   b\n2. c", (0, 0), (1, 1), "", "1. \n2. c", 3),
        ("a\n\n> b\n>\n> c\n\nd", (1, 0), (3, 1), "", "a\n\n> \n\nd", 5),
        ("a\n\nb\n\nc\n\nd", (1, 0), (2, 1), "", "a\n\n\n\nd", 3),
        ("## He there\n\npara", (0, 3), (1, 2), "", "## He ra", 6),
        ("## He there ##\n\npara", (0, 3), (1, 2), "", "## He ra", 6),
        ("Hi there\n===\n\npara", (0, 3), (1, 2), "", "Hi ra\n===", 3),
        ("para one\n\n## Head ##\ntext", (0, 5), (1, 2), "", "para ad\n\ntext", 5),
        ("para one\n\nHead\n---\n***", (0, 5), (1, 2), "", "para ad\n***", 5),
        ("para one\n\nHead\n===\n---", (0, 5), (1, 2), "", "para ad\n\n---", 5),
        ("para one\n\n# Head\ntext", (0, 5), (1, 4), "", "para \n\ntext", 5),
        ("p\n# h\ntext", (1, 0), (2, 2), "", "p\n\nxt", 3),
        ("> p\n> # h\n> text", (1, 0), (2, 2), "", "> p\n>\n> xt", 8),
        ("- a\n- b\n- cd", (1, 0), (2, 1), "", "- a\n- d", 6),
        ("a **bc**\n\n*de* f", (0, 3), (1, 1), "", "a **b***e* f", 5),
        ("one\n\n> two\n> three", (0, 1), (1, 1), "", "owo\nthree", 1),
        ("> one\n\n> two\n> three", (0, 1), (1, 1), "", "> owo\n> three", 3),
        ("- abc\n\n  def", (0, 0), (1, 1), "", "- ef", 2),
        ("1.  abc\n\n    def", (0, 0), (1, 1), "", "1.  ef", 4),
        ("-\n  - a\n\n  bcd", (0, 0), (1, 1), "", "- cd", 2),
        ("1. First\n2. Second\n   1. One\n   2. Two", (0, 4), (2, 0), "", "1. FirsOne\n2. Two", 7),
        ("- a\n-\n- b", (0, 0), (1, 0), "X", "- X\n- b", 3),
        ("a\n\n<div>\n\n- b\n- c", (1, 2), (2, 0), "", "a\n\n<d\n\n- b\n- c", 5),
        ("a\n\n<div>\n\n- b\n- cd\n- e", (1, 2), (3, 1), "", "a\n\n<d\n- d\n- e", 5),
        ("- - abc\n\n  # def", (0, 0), (1, 1), "", "- # ef", 4),
        ("- abc\n\n  > def\n  > g", (0, 0), (1, 1), "", "- > ef\n  > g", 4),
        ("# h\n\n1.  a\n\n    bcd", (0, 0), (2, 1), "", "cd", 0),
        ("> # h\n>\n> 1.  a\n>\n>     bcd", (0, 0), (4, 1), "", "> cd", 2),
    ] as [(String, (Int, Int), (Int, Int), String, String, Int)])
    func joinsWhatRemains(source: String, start: (Int, Int), end: (Int, Int), text: String, expected: String, cursor: Int) {
        let result = edit(source, start, end, text)
        #expect(result.source == expected)
        #expect(result.cursor == cursor)
    }

    @Test(arguments: [
        ("a b\n\n```\ncode\nmore\n```\n\nz", (0, 2), (1, 5), "", "a \n\n```\nmore\n```\n\nz", 2),
        ("a b\n\n```\ncode\nmore\n```\n\nz", (0, 2), (1, 2), "X", "a X\n\n```\nde\nmore\n```\n\nz", 3),
        ("a b\n\n```\ncode\nmore\n```\n\nz", (0, 0), (1, 2), "", "```\nde\nmore\n```\n\nz", 4),
        ("```\ncode\n```\n\npara one", (0, 2), (1, 5), "X", "```\ncoX\n```\n\none", 7),
        ("- ```\n  code\n  ```\n\npara one", (0, 2), (1, 5), "X\nY", "- ```\n  coX\n  Y\n  ```\n\none", 15),
        ("```\nab\n```\n\nc\n\n```\nde\n```", (0, 1), (2, 1), "", "```\na\n```\n\n```\ne\n```", 5),
        ("a b\n\n| c |\n|---|", (0, 2), (1, 0), "", "a \n\n| c |\n|---|", 2),
        ("a b\n\n| c |\n|---|", (0, 2), (1, 1), "", "a ", 2),
        ("| c |\n|---|\n\na b", (0, 1), (1, 2), "", "| c |\n|---|\n\nb", 13),
        ("a b\n\n# c\n    d", (0, 2), (2, 1), "", "a ", 2),
        ("a bc\n\n# c\n    de", (0, 3), (2, 1), "", "a b\n\n    e", 3),
        ("# h\n\n1.  a\n\n    ```\n    bc\n    d\n    ```\n\ne", (0, 0), (2, 1), "", "```\nc\nd\n```\n\ne", 4),
        ("- a\n\n  ```\n  bc\n  ```", (0, 0), (1, 1), "", "- ```\n  c\n  ```", 8),
    ] as [(String, (Int, Int), (Int, Int), String, String, Int)])
    func codeAndTablesStayApart(source: String, start: (Int, Int), end: (Int, Int), text: String, expected: String, cursor: Int) {
        let result = edit(source, start, end, text)
        #expect(result.source == expected)
        #expect(result.cursor == cursor)
    }

    @Test func activeEndsKeepTheirSource() {
        #expect(edit("## He there\n\n- item two", (0, 5), (1, 5), "", active: 0).source == "## Hetwo")
        #expect(edit("para one\n\n- item two", (0, 5), (1, 7), "", active: 12).source == "para two")
        #expect(edit("para one\n\n- item two", (0, 0), (1, 7), "", active: 12).source == "- two")
        #expect(edit("```\nab\n```\n\npara", (0, 5), (1, 2), "", active: 1).source == "```\na\n```\n\nra")
        #expect(edit("a **bc** d\n\ne", (0, 5), (1, 0), "", active: 1).source == "a **be")
    }

    @Test func typedTextStaysOutOfTables() {
        #expect(edit("| c |\n|---|\n\na b", (0, 1), (1, 2), "X").source == "| c |\n|---|\n\nXb")
        #expect(edit("| c |\n|---|\n\na b", (0, 1), (0, 1), "X").source == "| c |\n|---|\n\nX\n\na b")
        #expect(edit("- | c |\n  |---|", (0, 0), (0, 0), "X").source == "- X\n\n  | c |\n  |---|")
        #expect(edit("---\na: b\n---", (0, 0), (0, 0), "X").source == "---\na: b\n---\n\nX")
    }

    @Test func outOfRangePositionsClamp() {
        #expect(edit("a\n\nb", (-3, -1), (99, 99), "").source == "")
        #expect(edit("\n", (4, 2), (5, 1), "x").source == "\nx" || edit("\n", (4, 2), (5, 1), "x").source == "x\n")
    }
}

@MainActor @Suite struct BlocksBelowASelectionTests {
    @Test(arguments: [
        ("- fruit\n    - apple\n    - pear\n- veg", (0, 0), (0, 5), "", "- \n    - apple\n    - pear\n- veg", 2),
        ("Intro text\n\n- fruit\n    - apple\n    - pear\n- veg", (0, 10), (1, 0), "", "Intro textfruit\n- apple\n- pear\n- veg", 10),
        ("1. one\n\n   more one\n2. two\n3. three", (0, 0), (0, 3), "", "1. \n   more one\n2. two\n3. three", 3),
        ("Intro\n\n1. one\n\n   more one\n2. two", (0, 2), (1, 3), "X", "InX\n\nmore one\n\n2. two", 3),
        ("1. Run this:\n\n    ```sh\n    npm i\n    ```\n\n2. Then that", (0, 0), (0, 9), "", "1. \n    ```sh\n    npm i\n    ```\n\n2. Then that", 3),
        ("Intro\n\n- a\n  - b one\n  - c\n- d", (0, 0), (2, 2), "", "- one\n- c\n- d", 2),
    ] as [(String, (Int, Int), (Int, Int), String, String, Int)])
    func reviewedCases(source: String, start: (Int, Int), end: (Int, Int), text: String, expected: String, cursor: Int) {
        let result = edit(source, start, end, text)
        #expect(result.source == expected)
        #expect(result.cursor == cursor)
    }

    @Test(arguments: [
        ("- [ ] one\n\n  more\n- two", (0, 0), (0, 3), "", "- [ ] \n  more\n- two", 6),
        ("> 1. one\n>\n>    more\n> 2. two", (0, 0), (0, 3), "", "> 1. \n>    more\n> 2. two", 5),
        ("-\tfruit\n\t- apple\n- veg", (0, 0), (0, 5), "", "-\t\n\t- apple\n- veg", 2),
        ("ab\n\n-\tfruit\n\t- apple\n\t\t- red\n- veg", (0, 2), (1, 0), "", "abfruit\n- apple\n    - red\n- veg", 2),
        ("ab\n\n1.  one\n\n    ```\n    x\n      y\n    ```\n\n2.  two", (0, 2), (1, 3), "", "ab\n\n```\nx\n  y\n```\n\n2.  two", 2),
        ("> ab\n>\n> 1.  one\n>\n>     two\n>\n>     - three", (0, 2), (2, 3), "", "> ab\n>\n> two\n>\n> - three", 4),
        ("ab\n\n- one\n\n  > two\n  >\n  > - three\n- four", (0, 2), (1, 3), "", "ab\n\n  > two\n  >\n  > - three\n- four", 2),
        ("1. one\n\n   - two\n   - three\n2. four", (0, 0), (0, 3), "", "1. \n   - two\n   - three\n2. four", 3),
        ("- one\n\n  ## two\n- three", (0, 0), (0, 3), "", "- \n  ## two\n- three", 2),
    ] as [(String, (Int, Int), (Int, Int), String, String, Int)])
    func tasksQuotesTabsAndDeeperLists(source: String, start: (Int, Int), end: (Int, Int), text: String, expected: String, cursor: Int) {
        let result = edit(source, start, end, text)
        #expect(result.source == expected)
        #expect(result.cursor == cursor)
    }

    @Test(arguments: [
        ("- fruit\n    - apple\n        - gala\n        - fuji\n    - pear\n- veg", 0, "", "-   - gala\n    - fuji\n    - pear\n- veg", 6),
        ("- fruit\n    - apple\n        - gala\n        - fuji\n    - pear\n- veg", 2, "X", "-   - Xla\n    - fuji\n    - pear\n- veg", 7),
        ("- [ ] fruit\n    - [ ] apple\n        - [ ] gala\n        - [ ] fuji\n    - [ ] pear", 0, "", "-   - [ ] gala\n    - [ ] fuji\n    - [ ] pear", 10),
        ("- fruit\n    - apple\n        - gala\n\n          more\n    - pear", 0, "", "-   - gala\n\n      more\n    - pear", 6),
        ("- fruit\n    - apple\n        - gala\n            - red\n    - pear", 0, "", "-   - gala\n        - red\n    - pear", 6),
    ])
    func grandchildTakesThePlaceOfItsParent(source: String, end: Int, text: String, expected: String, cursor: Int) {
        let result = edit(source, (0, 0), (2, end), text)
        #expect(result.source == expected)
        #expect(result.cursor == cursor)
    }

    @Test func grandchildTakesThePlaceOfItsParentWithTabs() {
        let model = PageModel(source: edit("- fruit\n\t- apple\n\t\t- gala\n\t\t- fuji\n\t- pear\n- veg", (0, 0), (2, 0), "").source)
        #expect(model.blocks.map(\.text) == ["gala", "fuji", "pear", "veg"])
        #expect(model.blocks.map(\.block.containers.count) == [2, 2, 2, 1])
    }

    @Test(arguments: [
        ("- [ ] buy\n  - [ ] milk\n  - [x] eggs\n- [ ] clean", "- [ ] \n  - [ ] milk\n  - [x] eggs\n- [ ] clean"),
        ("- [ ] buy\n\n  - [ ] milk\n\n- [ ] clean", "- [ ] \n  - [ ] milk\n\n- [ ] clean"),
        ("- [ ] buy\n\n  ```\n  a\n  ```", "- [ ] \n  ```\n  a\n  ```"),
    ])
    func emptiedTaskKeepsWhatIsBelow(source: String, expected: String) {
        let end = PageModel(source: source).blocks[0].text.utf16.count
        let result = edit(source, (0, 0), (0, end), "")
        #expect(result.source == expected)
        #expect(result.cursor == 6)
    }

    @Test func pastedListTakesOverTheChildren() {
        #expect(edit("- a\n    - b\n- c", (0, 0), (0, 1), "one\n- two").source == "- one\n- two\n    - b\n- c")
    }

    @Test(arguments: [
        ("Intro\n\n```swift\nlet x = 1\n```\n\nAfter", (1, 9), (1, 18), "let y = 2", "Intro\n\n```swift\nlet y = 2\n```\n\nAfter", 25),
        ("Intro\n\n```swift\nlet x = 1\nlet z = 3\n```", (1, 9), (1, 28), "print(1)\nprint(2)", "Intro\n\n```swift\nprint(1)\nprint(2)\n```", 33),
        ("- step\n\n  ```sh\n  npm i\n  ```\n- next", (1, 10), (1, 15), "make", "- step\n\n  ```sh\n  make\n  ```\n- next", 22),
        ("---\ntitle: x\n---\n\nbody", (0, 4), (0, 12), "title: y", "---\ntitle: y\n---\n\nbody", 12),
        ("Intro\n\n```swift\nlet x = 1\n```\n\nAfter", (1, 9), (2, 5), "", "Intro\n\n```swift\n\n```", 16),
        ("Intro\n\n```swift\nlet x = 1\n```\n\nAfter", (1, 9), (2, 5), "X", "Intro\n\n```swift\nX\n```", 17),
        ("Intro\n\n```swift\nlet x = 1\n```\n\nAfter", (1, 9), (1, 18), "", "Intro\n\n```swift\n\n```\n\nAfter", 16),
    ] as [(String, (Int, Int), (Int, Int), String, String, Int)])
    func retypingAnActiveBlockKeepsItsFences(source: String, start: (Int, Int), end: (Int, Int), text: String, expected: String, cursor: Int) {
        let active = PageModel(source: source).blocks[start.0].block.range.lowerBound
        let result = edit(source, start, end, text, active: active)
        #expect(result.source == expected)
        #expect(result.cursor == cursor)
    }

    @Test(arguments: [
        ("- a\n\n- b\n\n    - c\n\n- d", (1, 1), "- \n    - c\n\n- d", 2),
        ("- [ ] a\n\n- [ ] b\n\n    - [ ] c\n\n- [ ] d", (1, 1), "- [ ] \n    - [ ] c\n\n- [ ] d", 6),
        ("- [ ] a\n\n  | x | y |\n  |---|---|\n\n- [ ] b\n\n    - c", (2, 1), "- [ ] \n    - c", 6),
    ] as [(String, (Int, Int), String, Int)])
    func emptyingLooseItemsKeepsTheChildrenOfTheLast(source: String, end: (Int, Int), expected: String, cursor: Int) {
        let result = edit(source, (0, 0), end, "")
        #expect(result.source == expected)
        #expect(result.cursor == cursor)
        var units = Array(result.source.utf16)
        units.insert(contentsOf: "Zed".utf16, at: result.cursor)
        let retyped = PageModel(source: String(decoding: units, as: UTF16.self)).blocks
        #expect(retyped.first { $0.text == "c" }?.block.containers.count == 2)
    }

    @Test func emptiedStepKeepsIndentedCodeBelowWhileEmpty() {
        let result = edit("- one\n\n      code\n- three", (0, 0), (0, 3), "")
        #expect(PageModel(source: result.source).blocks.contains { $0.text == "code" && $0.block.kind == .code(language: nil) })
    }

    @Test(arguments: [
        ("- one\n\n  [a]: http://x\n- two\n\n[a]", "a", Block.Kind.paragraph),
        ("- one\n\n  two\n  ===\n- three", "two", Block.Kind.heading(1)),
    ])
    func emptiedStepKeepsTheKindOfTheBlockBelow(source: String, text: String, kind: Block.Kind) {
        let result = edit(source, (0, 0), (0, 3), "")
        var units = Array(result.source.utf16)
        units.insert(contentsOf: "Zed".utf16, at: result.cursor)
        let retyped = PageModel(source: String(decoding: units, as: UTF16.self))
        #expect(retyped.blocks.contains { $0.text == text && $0.block.kind == kind })
        if text == "a" { #expect(retyped.blocks.last?.runs.contains { $0.styles.contains(.link("http://x")) } == true) }
    }

    @Test func emptyingFromAnActiveBlankLineKeepsTheQuote() {
        let source = "> intro\n>\n> > apple\n> >\n> > plum\n>\n> end"
        let result = edit(source, (1, 0), (3, 0), "", active: 8)
        #expect(result.source == "> intro\n> >\n> > plum\n>\n> end")
    }

    @Test func oneUndoRestoresTheBlocksBelow() {
        let source = "Intro text\n\n- fruit\n    - apple\n    - pear\n- veg"
        let model = PageModel(source: source)
        let edits = model.edits(replacing: DisplayPosition(block: 0, offset: 10), DisplayPosition(block: 1, offset: 0), with: "")
        let result = model.apply(edits.edits, cursor: edits.cursor)
        _ = model.apply(result.inverse, cursor: nil)
        #expect(model.source == source)
    }

    @Test func cursorStaysAtTheSelectionWhenNothingChanges() {
        let model = PageModel(source: "a\n\n| b |\n|---|\n\n---")
        let result = model.edits(replacing: DisplayPosition(block: 1, offset: 1), DisplayPosition(block: 2, offset: 0), with: "")
        #expect(result.edits == [])
        #expect(result.cursor == 14)
    }

    @Test func cutHTMLEndsBeforeTheRestOfAQuote() {
        let result = edit("<div>\nhello there\n</div>\n\n> one\n>\n> two\n>\n> three", (0, 12), (3, 1), "")
        #expect(result.source == "<div>\nhello \n\n>\n> wo\n>\n> three")
    }
}

@MainActor @Suite struct SelectedMarkdownTests {
    private func markdown(_ source: String, _ start: Place, _ end: Place, active: Int? = nil) -> String {
        let model = PageModel(source: source)
        _ = model.activate(at: active)
        return model.markdown(
            from: DisplayPosition(block: start.block, offset: start.offset), to: DisplayPosition(block: end.block, offset: end.offset))
    }

    @Test(arguments: [
        ("a **bc** d", (0, 2), (0, 4), "**bc**"),
        ("a **bc** d", (0, 2), (0, 3), "b"),
        ("a **bc** d", (0, 4), (0, 1), " **bc**"),
        ("a **b *cd*** e", (0, 3), (0, 6), " *cd*"),
        ("a **bc** d", (0, 2), (0, 2), ""),
        ("## Hi ##", (0, 0), (0, 2), "## Hi ##"),
        ("## Hi ##", (0, 0), (0, 1), "H"),
        ("> one\n> two", (0, 1), (0, 5), "ne\nt"),
        ("> ```\n> a\n> bc\n> ```", (0, 0), (0, 3), "a\nb"),
        ("- ```\n  a\n  ```", (0, 0), (0, 1), "- ```\n  a\n  ```"),
        ("- a\n\n  b", (1, 0), (1, 1), "b"),
        ("1.  a\n\n    ```\n    b\n    ```", (1, 0), (1, 1), "```\nb\n```"),
    ] as [(String, (Int, Int), (Int, Int), String)])
    func inOneBlock(source: String, start: (Int, Int), end: (Int, Int), expected: String) {
        #expect(markdown(source, start, end) == expected)
    }

    @Test(arguments: [
        ("# A\n\nb\n\n\n- c\n- d\n", (0, 0), (3, 1), "# A\n\nb\n\n\n- c\n- d"),
        ("Para one\n\n- item two\n- three", (0, 5), (2, 5), "one\n\n- item two\n- three"),
        ("a\n\n- item two", (0, 0), (1, 4), "a\n\n- item"),
        ("a\n\nb", (0, 1), (1, 0), ""),
        ("a\n\n```sh\nx\ny\n```", (0, 0), (1, 1), "a\n\n```sh\nx\n```"),
        ("```sh\nx\ny\n```\n\na", (0, 2), (1, 1), "```sh\ny\n```\n\na"),
        ("# Head\ntext", (0, 2), (1, 4), "ad\n\ntext"),
        ("Head\n===\n\ntext", (0, 2), (1, 2), "ad\n\nte"),
        ("text\n\nHead\n===", (0, 2), (1, 2), "xt\n\nHe\n==="),
        ("1. one\n2. two", (0, 1), (1, 3), "ne\n\n2. two"),
        ("- ab\n  - c", (0, 1), (1, 1), "b\n- c"),
        ("1.  a\n\n    bc\n\n    d", (1, 0), (2, 1), "bc\n\nd"),
        ("1.  ab\n\n    ```\n    c\n    ```\n2.  d", (0, 1), (2, 1), "b\n\n```\nc\n```\n2.  d"),
        ("> one\n> two\n\nb", (0, 1), (1, 1), "ne\ntwo\n\nb"),
        ("a **bc**\n\n*de* f", (0, 3), (1, 1), "c\n\nd"),
    ] as [(String, (Int, Int), (Int, Int), String)])
    func acrossBlocks(source: String, start: (Int, Int), end: (Int, Int), expected: String) {
        #expect(markdown(source, start, end) == expected)
    }

    @Test func activeBlocksGiveWhatIsSelected() {
        #expect(markdown("a **bc** d", (0, 3), (0, 6), active: 0) == "*bc")
        #expect(markdown("## Hi\n\nb", (0, 3), (1, 1), active: 0) == "Hi\n\nb")
        #expect(markdown("## Hi\n\nb", (0, 0), (1, 1), active: 0) == "## Hi\n\nb")
    }
}

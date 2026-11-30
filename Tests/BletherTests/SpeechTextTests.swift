import XCTest
@testable import Blether

final class SpeechTextTests: XCTestCase {
    func testDropsFencedCodeBlocks() {
        XCTAssertEqual(SpeechText.stripMarkdown("before\n```swift\nlet x = 1\n```\nafter"), "before\n\nafter")
    }

    func testKeepsLinkTextDropsURL() {
        XCTAssertEqual(SpeechText.stripMarkdown("see [the docs](https://example.com/x) now"), "see the docs now")
    }

    func testUnwrapsInlineCode() {
        XCTAssertEqual(SpeechText.stripMarkdown("run `make test` twice"), "run make test twice")
    }

    func testDropsHeadingHashes() {
        XCTAssertEqual(SpeechText.stripMarkdown("## Title\nbody"), "Title\nbody")
    }

    func testDropsListBullets() {
        XCTAssertEqual(SpeechText.stripMarkdown("- one\n* two\n  - three"), "one\ntwo\nthree")
    }

    func testDropsListNumbering() {
        XCTAssertEqual(SpeechText.stripMarkdown("1. one\n2. two\n10. ten"), "one\ntwo\nten")
    }

    func testRemovesRemainingAsterisks() {
        XCTAssertEqual(SpeechText.stripMarkdown("**bold** and *italic* and a*b"), "bold and italic and ab")
    }

    func testCollapsesThreeOrMoreNewlines() {
        XCTAssertEqual(SpeechText.stripMarkdown("a\n\n\n\nb\n\n\nc"), "a\n\nb\n\nc")
    }

    /// The bullet regex swallows the blank line before a list; the Python original does the same.
    func testMixedExample() {
        let input = """
        # Done

        I changed **two** files:

        - `Makefile`, see [the notes](https://example.com)
        - `project.yml`

        ```sh
        make test
        ```



        All green.
        """
        XCTAssertEqual(SpeechText.stripMarkdown(input), "Done\n\nI changed two files:\nMakefile, see the notes\nproject.yml\n\nAll green.")
    }
}

final class SpeechTextHelpersTests: XCTestCase {
    func testCapLeavesShortTextAlone() {
        XCTAssertEqual(SpeechText.cap("short", limit: 10), "short")
    }

    func testCapCutsAtLastSpaceAndMarksTheCut() {
        XCTAssertEqual(SpeechText.cap("one two three four", limit: 12), "one two…")
    }

    func testCapWithNoSpaceCutsHard() {
        XCTAssertEqual(SpeechText.cap("abcdefghij", limit: 5), "abcde…")
    }

    func testFirstLineSkipsBlankLines() {
        XCTAssertEqual(SpeechText.firstLine("\n\n  Oh joy.  \nmore"), "Oh joy.")
        XCTAssertEqual(SpeechText.firstLine("  \n "), "")
    }
}

final class ShortenPathsTests: XCTestCase {
    func testAPathBecomesItsFileNameWithoutFoldersOrExtension() {
        XCTAssertEqual(SpeechText.shortenPaths("See Sources/Blether/Speech/ReplyPlanner.swift for it."), "See ReplyPlanner for it.")
    }

    func testLineNumbersAndRangesGo() {
        XCTAssertEqual(SpeechText.shortenPaths("Sources/Blether/SpeechText.swift:42 and Tests/A.swift:10-20, then x/B.swift:3:7."), "SpeechText and A, then B.")
    }

    func testTheSameFileNamedSeveralTimesIsShortEveryTime() {
        let path = "Sources/Blether/Speech/ReplyPlanner.swift"
        XCTAssertEqual(SpeechText.shortenPaths("\(path) calls \(path), so \(path):12 wins."), "ReplyPlanner calls ReplyPlanner, so ReplyPlanner wins.")
    }

    func testRootedPathsShortenWithOrWithoutAnExtension() {
        XCTAssertEqual(SpeechText.shortenPaths("The log is ~/Library/Logs/blether.log and uv is in /opt/homebrew/bin/uv."), "The log is blether and uv is in uv.")
        XCTAssertEqual(SpeechText.shortenPaths("Look in ~/Library/Logs/ first."), "Look in Logs first.")
    }

    func testAWebLinkBecomesItsHost() {
        XCTAssertEqual(SpeechText.shortenPaths("It is at https://huggingface.co/Ekam/Libra-TTS."), "It is at huggingface.co.")
        XCTAssertEqual(SpeechText.shortenPaths("(see http://www.example.com/a?b=c)"), "(see example.com)")
        XCTAssertEqual(SpeechText.shortenPaths("Try https://example.com"), "Try example.com")
    }

    func testWordsWithASlashButNoFileShapeAreLeftAlone() {
        let text = "Use and/or, 24/7, TCP/IP, 1/2, km/h and 30/11/2026. Sources/Blether/ is a folder."
        XCTAssertEqual(SpeechText.shortenPaths(text), text)
    }

    func testDotFilesKeepTheirName() {
        XCTAssertEqual(SpeechText.shortenPaths("Edit the repo/.gitignore now."), "Edit the .gitignore now.")
    }

    func testTextWithoutSlashesIsUnchanged() {
        let text = "Done. ReplyPlanner.swift changed and the tests pass.\n\nAll green."
        XCTAssertEqual(SpeechText.shortenPaths(text), text)
    }
}

import Foundation
import Testing

@testable import LefteyeCommand

@Suite struct CommandArgumentsTests {
    @Test func noArgumentsAsksForFiles() {
        #expect(CommandArguments.parse([]) == .missingFiles)
    }

    @Test func filesAreOpened() {
        #expect(CommandArguments.parse(["README.md", "b.md"]) == .open(["README.md", "b.md"]))
    }

    @Test func helpAndVersion() {
        #expect(CommandArguments.parse(["--help"]) == .help)
        #expect(CommandArguments.parse(["--version"]) == .version)
        #expect(CommandArguments.parse(["a.md", "--help"]) == .help)
        #expect(CommandArguments.parse(["--version", "--help"]) == .help)
    }

    @Test func unknownOptionIsRejected() {
        #expect(CommandArguments.parse(["-x", "a.md"]) == .unknownOption("-x"))
        #expect(CommandArguments.parse(["--verbose"]) == .unknownOption("--verbose"))
    }

    @Test func doubleDashEndsOptions() {
        #expect(CommandArguments.parse(["--", "--help", "-x.md"]) == .open(["--help", "-x.md"]))
        #expect(CommandArguments.parse(["--"]) == .missingFiles)
    }

    @Test func singleDashIsAFile() {
        #expect(CommandArguments.parse(["-"]) == .open(["-"]))
    }

    @Test func usageNamesTheFormAndBothOptions() {
        let lines = CommandArguments.usage.split(separator: "\n").map(String.init)
        #expect(lines.first == "Usage: lefteye <file>...")
        #expect(CommandArguments.usage.contains("--help"))
        #expect(CommandArguments.usage.contains("--version"))
        #expect(CommandArguments.usage.hasSuffix("\n"))
    }

    @Test func usageSaysWhichFilesOpen() {
        #expect(CommandArguments.usage.contains("text files"))
        #expect(CommandArguments.usage.contains("folders"))
    }
}

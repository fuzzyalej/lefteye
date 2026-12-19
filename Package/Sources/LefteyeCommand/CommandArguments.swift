public enum CommandRequest: Equatable, Sendable {
    case open([String])
    case help
    case version
    case missingFiles
    case unknownOption(String)
}

public enum CommandArguments {
    public static let usage = """
        Usage: lefteye <file>...
        Opens Markdown and other text files in Lefteye.
        Missing files, folders, and files that aren't text are skipped with an error.

        Options:
          --help      Show this help.
          --version   Show the version of Lefteye.

        """

    public static func parse(_ arguments: [String]) -> CommandRequest {
        var files: [String] = []
        var options: [String] = []
        var optionsEnded = false
        for argument in arguments {
            if optionsEnded || argument == "-" || !argument.hasPrefix("-") {
                files.append(argument)
            } else if argument == "--" {
                optionsEnded = true
            } else {
                options.append(argument)
            }
        }
        if let unknown = options.first(where: { $0 != "--help" && $0 != "--version" }) { return .unknownOption(unknown) }
        if options.contains("--help") { return .help }
        if options.contains("--version") { return .version }
        return files.isEmpty ? .missingFiles : .open(files)
    }
}

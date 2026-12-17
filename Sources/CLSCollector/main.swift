import Foundation

do {
    let configuration = try Configuration.parse(
        Array(CommandLine.arguments.dropFirst())
    )
    let collector = try Collector(configuration: configuration)
    collector.run()
} catch CLIHelp.requested {
    print(Configuration.usage)
} catch {
    fputs("错误：\(error.localizedDescription)\n\n", stderr)
    fputs(Configuration.usage + "\n", stderr)
    Foundation.exit(1)
}

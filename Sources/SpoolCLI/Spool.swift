import ArgumentParser

public struct Spool: AsyncParsableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "spool",
        abstract: "Turn YouTube videos into playlists.",
        subcommands: [Auth.self, List.self, Add.self, DoctorCommand.self]
    )

    public init() {}
}

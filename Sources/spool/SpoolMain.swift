import SpoolCLI

/// Entry point. In an async context `Spool.main()` resolves to ArgumentParser's async overload.
@main
enum SpoolMain {
    static func main() async {
        await Spool.main()
    }
}

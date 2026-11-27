public enum SpoolError: Error, Equatable, CustomStringConvertible {
    case toolMissing(String)

    public var description: String {
        switch self {
        case .toolMissing(let name):
            return "\(name) not found on PATH. Install it with Homebrew."
        }
    }
}

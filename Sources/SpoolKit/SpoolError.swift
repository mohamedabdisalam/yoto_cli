public enum SpoolError: Error, Equatable, CustomStringConvertible {
    case toolMissing(String)
    case authDenied(String)
    case authStateMismatch
    case authMissingCode
    case authBadCallback
    case portInUse(UInt16)
    case authTimeout

    public var description: String {
        switch self {
        case .toolMissing(let name):
            return "\(name) not found on PATH. Install it with Homebrew."
        case .authDenied(let message):
            return "Sign-in was denied: \(message)"
        case .authStateMismatch:
            return "Sign-in response did not match this login attempt (state mismatch); please retry."
        case .authMissingCode:
            return "Sign-in response did not include an authorization code."
        case .authBadCallback:
            return "Sign-in callback request was not understood."
        case .portInUse(let port):
            return "Port \(port) is in use; close the other program and retry."
        case .authTimeout:
            return "Timed out waiting for sign-in to finish in the browser."
        }
    }
}

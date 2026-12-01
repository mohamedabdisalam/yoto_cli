import Foundation

public enum SpoolError: Error, Equatable, CustomStringConvertible {
    case toolMissing(String)
    case authDenied(String)
    case authStateMismatch
    case authMissingCode
    case authBadCallback
    case portInUse(UInt16)
    case authTimeout
    case badToken
    case missingClientID
    case keychain(Int32)
    case notSignedIn
    case sessionExpired
    case missingRefreshToken
    case http(status: Int, body: String)
    case transcodeTimeout(title: String, seconds: Int)
    case videoUnavailable(url: String, reason: String)
    case overDurationCap(url: String, minutes: Int)
    case emptyTitle
    case noURLs
    case authExchangeFailed(String)
    case stepFailed(step: String, title: String, underlying: String)
    case badPlaylist(cardId: String)
    case playlistNotFound(String)
    case playlistAmbiguous([CardSummary])
    case nothingToAdd
    case verifyFailed(cardId: String, backup: String)
    case updateUncertain(cardId: String, backup: String, underlying: String)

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
        case .badToken:
            return "The access token could not be read."
        case .missingClientID:
            return "No Yoto client ID. Run `spool auth login` or set SPOOL_CLIENT_ID."
        case .keychain(let status):
            return "Keychain error (OSStatus \(status))."
        case .notSignedIn:
            return "Not signed in, run `spool auth login`."
        case .sessionExpired:
            return "Session expired, run `spool auth login`."
        case .missingRefreshToken:
            return "Sign-in response did not include a refresh token; run `spool auth login` again."
        case .http(let status, let body):
            return "HTTP \(status): \(body)"
        case .transcodeTimeout(let title, let seconds):
            return "Yoto is still transcoding \(title) after \(seconds)s."
        case .videoUnavailable(let url, let reason):
            return "Could not get \(url): \(reason)"
        case .overDurationCap(let url, let minutes):
            return "\(url) is longer than the \(minutes)-minute limit. Use --max-minutes to allow it."
        case .emptyTitle:
            return "Playlist title can't be empty."
        case .noURLs:
            return "Give at least one YouTube URL."
        case .authExchangeFailed(let reason):
            return "Yoto rejected the sign-in: \(reason)"
        case .stepFailed(let step, let title, let underlying):
            return "\(step) \"\(title)\" failed: \(underlying)"
        case .badPlaylist(let cardId):
            return "Playlist \(cardId) came back in a shape spool doesn't understand; nothing was changed."
        case .playlistNotFound(let query):
            return "No playlist called \"\(query)\". Run \"spool ls\" to see your playlists."
        case .playlistAmbiguous(let cards):
            let title = cards.first?.title ?? ""
            var lines = ["More than one playlist is called \"\(title)\":"]
            lines += cards.map { "  \($0.title) (\($0.cardId))" }
            lines.append("Run again with the card ID, e.g. --to \(cards.first?.cardId ?? "<cardId>").")
            return lines.joined(separator: "\n")
        case .nothingToAdd:
            return "Nothing to add: every video is already on the playlist."
        case .updateUncertain(let cardId, let backup, let underlying):
            return "Updating playlist \(cardId) may or may not have gone through (\(underlying)). Check it in the Yoto app. A copy from before the change is at \(backup)."
        case .verifyFailed(let cardId, let backup):
            return "Saved, but playlist \(cardId) doesn't look right afterwards. Check it in the Yoto app. A copy from before the change is at \(backup)."
        }
    }

    /// A user-facing message for any error. `DecodingError` keeps its full detail so an
    /// unexpected API response shape can be diagnosed.
    public static func message(for error: any Error) -> String {
        if let spool = error as? SpoolError { return spool.description }
        if error is DecodingError { return String(describing: error) }
        return error.localizedDescription
    }
}

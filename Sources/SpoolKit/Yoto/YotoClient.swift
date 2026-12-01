import Foundation

public protocol AccessTokenProvider: Sendable {
    func validAccessToken() async throws -> String
}

extension TokenManager: AccessTokenProvider {}

public struct CardSummary: Sendable, Equatable, Decodable {
    public var cardId: String
    public var title: String

    public init(cardId: String, title: String) {
        self.cardId = cardId
        self.title = title
    }
}

public struct YotoClient: Sendable {
    static let base = "https://api.yotoplay.com"

    private let http: HTTPClient
    private let tokens: AccessTokenProvider
    private let sleep: @Sendable (Duration) async throws -> Void

    public init(
        http: HTTPClient,
        tokens: AccessTokenProvider,
        sleep: @Sendable @escaping (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.http = http
        self.tokens = tokens
        self.sleep = sleep
    }

    // MARK: Responses

    private struct UploadURLResponse: Decodable {
        struct Upload: Decodable { var uploadId: String; var uploadUrl: URL? }
        var upload: Upload
    }

    private struct TranscodeResponse: Decodable {
        struct Transcode: Decodable {
            var transcodedSha256: String?
            var transcodedInfo: TranscodedInfo?
        }
        var transcode: Transcode
    }

    private struct CoverResponse: Decodable {
        struct Cover: Decodable { var mediaUrl: URL }
        var coverImage: Cover
    }

    private struct CreatedResponse: Decodable {
        struct Card: Decodable { var cardId: String }
        var card: Card
    }

    private struct MineResponse: Decodable { var cards: [CardSummary] }

    // MARK: API

    /// `uploadURL` is nil when Yoto already has the file; the caller should skip the PUT.
    public func requestUploadURL() async throws -> (uploadURL: URL?, uploadId: String) {
        let data = try await call("GET", "/media/transcode/audio/uploadUrl")
        let r = try JSONDecoder().decode(UploadURLResponse.self, from: data)
        return (r.upload.uploadUrl, r.upload.uploadId)
    }

    public func putAudio(_ file: URL, to uploadURL: URL, contentType: String) async throws {
        let body = try Data(contentsOf: file)
        let response = try await http.send(HTTPRequest(
            method: "PUT", url: uploadURL, headers: ["Content-Type": contentType], body: body))
        try Self.check(response)
    }

    public func waitForTranscode(uploadId: String, title: String, schedule: PollSchedule) async throws -> TranscodedTrack {
        let path = "/media/upload/\(Self.encodePath(uploadId))/transcoded?loudnorm=false"
        func poll() async throws -> TranscodedTrack? {
            let data = try await call("GET", path)
            let t = try JSONDecoder().decode(TranscodeResponse.self, from: data).transcode
            guard let sha = t.transcodedSha256 else { return nil }
            guard let info = t.transcodedInfo else {
                throw DecodingError.keyNotFound(
                    DecodingKeys.transcodedInfo,
                    .init(codingPath: [], debugDescription: "transcodedInfo missing for a finished transcode"))
            }
            return TranscodedTrack(title: title, sha256: sha, info: info)
        }
        if let track = try await poll() { return track }
        for delay in schedule.delays {
            try await sleep(delay)
            if let track = try await poll() { return track }
        }
        let seconds = Int((Double(schedule.totalMilliseconds) / 1000).rounded())
        throw SpoolError.transcodeTimeout(title: title, seconds: seconds)
    }

    private enum DecodingKeys: String, CodingKey { case transcodedInfo }

    public func uploadCover(imageData: Data, contentType: String) async throws -> URL {
        let data = try await call(
            "POST", "/media/coverImage/user/me/upload?autoconvert=true&coverType=default",
            body: imageData, contentType: contentType)
        return try JSONDecoder().decode(CoverResponse.self, from: data).coverImage.mediaUrl
    }

    public func createContent(_ request: ContentRequest) async throws -> String {
        let body = try JSONEncoder().encode(request)
        let data = try await call("POST", "/content", body: body, contentType: "application/json")
        return try JSONDecoder().decode(CreatedResponse.self, from: data).card.cardId
    }

    public func listMine() async throws -> [CardSummary] {
        let data = try await call("GET", "/content/mine")
        return try JSONDecoder().decode(MineResponse.self, from: data).cards
    }

    /// The playlist as Yoto returns it, unwrapped from `{"card": …}` when wrapped. Never asks for
    /// playable (signed) URLs, so tracks keep their `yoto:#` form and can be sent back unchanged.
    public func getContent(cardId: String) async throws -> JSONValue {
        let data = try await call("GET", "/content/\(Self.encodePath(cardId))")
        let value = try JSONDecoder().decode(JSONValue.self, from: data)
        let card = value["card"] ?? value
        guard case .object = card else { throw SpoolError.badPlaylist(cardId: cardId) }
        return card
    }

    /// Overwrites the playlist named by the body's `cardId` with `card`.
    public func updateContent(_ card: JSONValue) async throws {
        let body = try JSONEncoder().encode(card)
        _ = try await call("POST", "/content", body: body, contentType: "application/json")
    }

    /// Only for the live test's cleanup; not part of the public API.
    func deleteContent(cardId: String) async throws {
        _ = try await call("DELETE", "/content/\(Self.encodePath(cardId))")
    }

    // MARK: Plumbing

    private func call(_ method: String, _ path: String, body: Data? = nil, contentType: String? = nil) async throws -> Data {
        let token = try await tokens.validAccessToken()
        var headers = ["Authorization": "Bearer \(token)", "Accept": "application/json"]
        if let contentType { headers["Content-Type"] = contentType }
        // Paths are built from constants and percent-encoded ids, so this cannot fail.
        let url = URL(string: Self.base + path)!
        let response = try await http.send(HTTPRequest(method: method, url: url, headers: headers, body: body))
        try Self.check(response)
        return response.body
    }

    private static func check(_ response: HTTPResponse) throws {
        guard (200..<300).contains(response.status) else {
            throw SpoolError.http(status: response.status, body: HTTPErrorBody.summary(response.body))
        }
    }

    private static func encodePath(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? s
    }
}

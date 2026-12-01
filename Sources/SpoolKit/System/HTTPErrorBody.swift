import Foundation

/// Turns an error response body into a short, single-line reason that is safe to print.
///
/// Bodies can be large HTML pages or S3 XML that echoes signed-request details, so only a
/// known JSON message field, or the first 200 characters of the text, is ever kept.
enum HTTPErrorBody {
    static let limit = 200

    static func summary(_ data: Data) -> String {
        let text = jsonMessage(data) ?? String(decoding: data, as: UTF8.self)
        let oneLine = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return oneLine.count > limit ? oneLine.prefix(limit) + "…" : oneLine
    }

    /// `error_description`, `message` or `error`, including Yoto's nested `{"error": {"code", "message"}}`.
    private static func jsonMessage(_ data: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let s = obj["error_description"] as? String { return s }
        if let s = obj["message"] as? String { return s }
        if let s = obj["error"] as? String { return s }
        if let nested = obj["error"] as? [String: Any] {
            if let s = nested["message"] as? String { return s }
            if let s = nested["code"] as? String { return s }
        }
        return nil
    }
}

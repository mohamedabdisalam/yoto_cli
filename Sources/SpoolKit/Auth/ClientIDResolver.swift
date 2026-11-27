import Foundation

public enum ClientIDResolver {
    private struct Config: Codable { var clientID: String }

    public static func resolve(environment: [String: String], configURL: URL) throws -> String {
        if let id = environment["SPOOL_CLIENT_ID"], !id.isEmpty { return id }
        if let data = try? Data(contentsOf: configURL),
           let config = try? JSONDecoder().decode(Config.self, from: data),
           !config.clientID.isEmpty {
            return config.clientID
        }
        throw SpoolError.missingClientID
    }

    public static func save(_ id: String, configURL: URL) throws {
        try AtomicFile.write(JSONEncoder().encode(Config(clientID: id)), to: configURL)
    }
}

//
//  JevClient.swift
//  BROKE
//

import Foundation

/// JSON for TypeSafe request fields that take a string, an array or an object (`state`, `instructions`).
indirect enum JSONValue: Encodable, Equatable {
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let s): try c.encode(s)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }
}

/// A TypeSafe Noul question: the probability that the answer is yes.
struct JevNoul: Encodable, Equatable {
    struct Criteria: Encodable, Equatable {
        let `true`: String
        let `false`: String
    }

    let type = "noul"
    let instructions: JSONValue
    var criteria: Criteria? = nil
}

/// Calls TypeSafe's System One endpoint (Jev) with Noul questions.
struct JevClient {
    typealias Send = (URLRequest) async throws -> (Data, URLResponse)

    enum Failure: Error {
        case missingKey
        case http(Int)
        case badResponse
    }

    let apiKey: String
    var send: Send = { try await URLSession.shared.data(for: $0) }

    init(apiKey: String = Secrets.typesafeAPIKey, send: Send? = nil) {
        self.apiKey = apiKey
        if let send { self.send = send }
    }

    private struct Request: Encodable {
        let model = "jev-latest"
        let state: JSONValue
        let questions: [String: JevNoul]
    }

    private struct Response: Decodable {
        struct Answer: Decodable { let noul: Double? }
        let answers: [String: Answer]
    }

    /// The `noul` value per question id. Throws on a missing key, an HTTP error or an unreadable reply.
    func nouls(state: JSONValue, questions: [String: JevNoul]) async throws -> [String: Double] {
        guard !apiKey.isEmpty else { throw Failure.missingKey }
        var request = URLRequest(url: URL(string: "https://api.typesafe.ai/v1/systemone")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(Request(state: state, questions: questions))
        let (data, response) = try await send(request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw Failure.http(status) }
        guard let decoded = try? JSONDecoder().decode(Response.self, from: data) else { throw Failure.badResponse }
        return decoded.answers.compactMapValues(\.noul)
    }
}

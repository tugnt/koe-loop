import Foundation

nonisolated protocol LessonProviding: Sendable {
    func loadLessons() async throws -> [LessonSummary]
    func loadLesson(id: Int) async throws -> LessonDetail
}

nonisolated struct LiveLessonProvider: LessonProviding {
    private let baseURL: URL?
    private let session: URLSession
    private let courseSlug: String

    init(baseURL: URL? = nil, courseSlug: String = "hoi-thoai-trung-cap-1", session: URLSession = .shared) {
        if let baseURL {
            self.baseURL = Self.validated(baseURL.absoluteString)
        } else {
            let environmentURL = ProcessInfo.processInfo.environment["SHADOWING_API_BASE_URL"]
            let bundledURL = Bundle.main.object(forInfoDictionaryKey: "SHADOWING_API_BASE_URL") as? String
            self.baseURL = Self.validated(environmentURL) ?? Self.validated(bundledURL)
        }
        self.session = session
        self.courseSlug = courseSlug
    }

    private static func validated(_ value: String?) -> URL? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty,
            let components = URLComponents(string: value),
            let scheme = components.scheme?.lowercased(), Self.allowedSchemes.contains(scheme),
            components.host?.isEmpty == false
        else { return nil }
        return components.url
    }

    private static var allowedSchemes: [String] {
        #if DEBUG
            ["http", "https"]
        #else
            ["https"]
        #endif
    }

    func loadLessons() async throws -> [LessonSummary] {
        let response: LessonListResponse = try await get("/api/v1/courses/\(courseSlug)/lessons")
        return response.lessons
    }

    func loadLesson(id: Int) async throws -> LessonDetail {
        try await get("/api/v1/lessons/\(id)")
    }

    @concurrent
    private func get<Response: Decodable & Sendable>(_ path: String) async throws -> Response {
        guard let baseURL else { throw LessonProviderError.configurationMissing }
        let url = baseURL.appending(path: path)
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let response = response as? HTTPURLResponse else { throw LessonProviderError.invalidResponse }
        guard (200..<300).contains(response.statusCode) else {
            throw LessonProviderError.httpStatus(response.statusCode)
        }
        do {
            return try JSONDecoder().decode(Response.self, from: data)
        } catch {
            throw LessonProviderError.decoding(error.localizedDescription)
        }
    }
}

nonisolated enum LessonProviderError: LocalizedError {
    case configurationMissing
    case invalidResponse
    case httpStatus(Int)
    case decoding(String)

    var errorDescription: String? {
        switch self {
        case .configurationMissing:
            "Set SHADOWING_API_BASE_URL to a reachable HTTPS server. Debug builds may use HTTP for development."
        case .invalidResponse: "The server response was invalid."
        case .httpStatus(let code): "The server returned HTTP \(code)."
        case .decoding(let message): "Couldn't read the lesson data. \(message)"
        }
    }
}

import Foundation
import Testing

@testable import Japanese_Shadowing

struct LessonProviderIntegrationTests {
    @Test func decodesSuccessfulHTTPResponse() async throws {
        let lessons = try await provider().loadLessons()
        #expect(lessons.count == 1)
        #expect(lessons[0].id == 3)
        #expect(lessons[0].topicJa == "家族")
    }

    @Test func rejectsNonSuccessHTTPStatus() async throws {
        do {
            _ = try await provider(courseSlug: "status").loadLessons()
            Issue.record("Expected HTTP 503 to fail")
        } catch LessonProviderError.httpStatus(let status) {
            #expect(status == 503)
        }
    }

    @Test func rejectsMalformedAndIncompleteJSON() async throws {
        for path in ["invalid-json", "missing-fields", "empty"] {
            do {
                _ = try await provider(courseSlug: path).loadLessons()
                Issue.record("Expected \(path) to fail decoding")
            } catch LessonProviderError.decoding {
                // The response reached the real decoder and failed its schema validation.
            }
        }
    }

    @Test func propagatesTransportFailure() async throws {
        do {
            _ = try await provider(courseSlug: "transport-failure").loadLessons()
            Issue.record("Expected the transport failure to propagate")
        } catch let error as URLError {
            #expect(error.code == .notConnectedToInternet)
        }
    }

    @Test func invalidConfigurationFailsWithoutLocalhostFallback() async throws {
        let provider = LiveLessonProvider(baseURL: URL(fileURLWithPath: "/tmp/not-an-http-endpoint"))
        do {
            _ = try await provider.loadLessons()
            Issue.record("Expected invalid API configuration to fail before making a request")
        } catch LessonProviderError.configurationMissing {
            // Invalid or missing configuration must not silently target localhost.
        }
    }

    private func provider(courseSlug: String = "success") -> LiveLessonProvider {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FixtureURLProtocol.self]
        let session = URLSession(configuration: configuration)
        return LiveLessonProvider(
            baseURL: URL(string: "https://koe-loop.invalid")!, courseSlug: courseSlug,
            session: session)
    }
}

nonisolated private final class FixtureURLProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let path = request.url?.path.split(separator: "/").dropLast().last.map(String.init) ?? ""
        switch path {
        case "success":
            respond(
                status: 200,
                body: Data(
                    #"{"lessons":[{"id":3,"lesson_no":3,"title_vi":"Gia đình","topic_ja":"家族","topic_vi":"Gia đình","total_parts":1,"total_items":2,"total_duration_sec":18}]}"#
                        .utf8))
        case "status":
            respond(status: 503, body: Data(#"{"error":"unavailable"}"#.utf8))
        case "invalid-json":
            respond(status: 200, body: Data("not-json".utf8))
        case "missing-fields":
            respond(status: 200, body: Data(#"{"lessons":[{}]}"#.utf8))
        case "empty":
            respond(status: 200, body: Data())
        default:
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
        }
    }

    override func stopLoading() {}

    private func respond(status: Int, body: Data) {
        guard let url = request.url,
            let response = HTTPURLResponse(
                url: url, statusCode: status, httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"])
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
}

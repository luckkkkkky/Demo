import XCTest
@testable import TranslateDemo

final class DeepSeekOnlineTranslationServiceTests: XCTestCase {
    private var suiteNames: [String] = []

    override func tearDown() {
        MockDeepSeekURLProtocol.requestHandler = nil

        for suiteName in suiteNames {
            UserDefaults(suiteName: suiteName)?.removePersistentDomain(forName: suiteName)
        }

        suiteNames.removeAll()
        super.tearDown()
    }

    func testRuntimeStatusIsUnavailableWhenAPIKeyMissing() {
        let defaults = makeDefaults()
        let configurationStore = DeepSeekConfigurationStore(
            defaults: defaults,
            bundle: Bundle(for: Self.self)
        )
        let service = DeepSeekOnlineTranslationService(
            configurationStore: configurationStore,
            urlSession: makeSession()
        )

        let status = service.runtimeStatus()

        XCTAssertFalse(status.isAvailable)
        XCTAssertTrue(status.needsAPIKey)
        XCTAssertEqual(status.providerName, "DeepSeek")
        XCTAssertEqual(status.modelName, "deepseek-chat")
    }

    func testTranslateBuildsRequestAndParsesTranslation() async throws {
        let defaults = makeDefaults()
        defaults.set("test-key", forKey: "DeepSeekAPIKey")
        let configurationStore = DeepSeekConfigurationStore(
            defaults: defaults,
            bundle: Bundle(for: Self.self)
        )
        let service = DeepSeekOnlineTranslationService(
            configurationStore: configurationStore,
            urlSession: makeSession()
        )

        MockDeepSeekURLProtocol.requestHandler = { request in
            XCTAssertEqual(request.url?.absoluteString, "https://api.deepseek.com/chat/completions")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-key")
            XCTAssertEqual(request.httpMethod, "POST")

            let body = try XCTUnwrap(self.requestBody(from: request))
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            XCTAssertEqual(json["model"] as? String, "deepseek-chat")
            XCTAssertEqual(json["temperature"] as? Double, 0)
            XCTAssertEqual(json["max_tokens"] as? Int, 48)

            let messages = try XCTUnwrap(json["messages"] as? [[String: Any]])
            XCTAssertEqual(messages.count, 2)
            XCTAssertTrue((messages[1]["content"] as? String ?? "").contains("Target language: English"))

            let responseObject: [String: Any] = [
                "choices": [
                    [
                        "message": [
                            "role": "assistant",
                            "content": "Take a look at the scenery"
                        ]
                    ]
                ]
            ]
            let responseData = try JSONSerialization.data(withJSONObject: responseObject)
            let response = HTTPURLResponse(
                url: try XCTUnwrap(request.url),
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            )!
            return (response, responseData)
        }

        let translation = try await service.translate(
            text: "看看风景",
            source: .chinese,
            target: .english
        )

        XCTAssertEqual(translation, "Take a look at the scenery")
    }

    func testTranslateSurfacesUnauthorizedError() async {
        let defaults = makeDefaults()
        defaults.set("expired-key", forKey: "DeepSeekAPIKey")
        let configurationStore = DeepSeekConfigurationStore(
            defaults: defaults,
            bundle: Bundle(for: Self.self)
        )
        let service = DeepSeekOnlineTranslationService(
            configurationStore: configurationStore,
            urlSession: makeSession()
        )

        MockDeepSeekURLProtocol.requestHandler = { request in
            let responseObject: [String: Any] = [
                "error": [
                    "message": "Invalid Authentication"
                ]
            ]
            let responseData = try JSONSerialization.data(withJSONObject: responseObject)
            let response = HTTPURLResponse(
                url: try XCTUnwrap(request.url),
                statusCode: 401,
                httpVersion: nil,
                headerFields: nil
            )!
            return (response, responseData)
        }

        do {
            _ = try await service.translate(text: "hello", source: .english, target: .chinese)
            XCTFail("Expected unauthorized error.")
        } catch {
            XCTAssertEqual(error.localizedDescription, OnlineTranslationError.unauthorized.localizedDescription)
        }
    }

    private func makeDefaults() -> UserDefaults {
        let suiteName = "DeepSeekOnlineTranslationServiceTests.\(UUID().uuidString)"
        suiteNames.append(suiteName)
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return defaults
    }

    private func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockDeepSeekURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    private func requestBody(from request: URLRequest) -> Data? {
        if let httpBody = request.httpBody {
            return httpBody
        }

        guard let stream = request.httpBodyStream else {
            return nil
        }

        stream.open()
        defer {
            stream.close()
        }

        let bufferSize = 1024
        var data = Data()
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
        defer {
            buffer.deallocate()
        }

        while stream.hasBytesAvailable {
            let read = stream.read(buffer, maxLength: bufferSize)
            if read < 0 {
                return nil
            }
            if read == 0 {
                break
            }
            data.append(buffer, count: read)
        }

        return data
    }
}

private final class MockDeepSeekURLProtocol: URLProtocol {
    static var requestHandler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let handler = Self.requestHandler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }

        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

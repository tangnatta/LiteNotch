import XCTest

@testable import LiteNotchUI

/// Answers every request from `routes` (path → status, body); unknown paths fail.
final class StubProtocol: URLProtocol {
    nonisolated(unsafe) static var routes: [String: (Int, String)] = [:]
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url, let (status, body) = Self.routes[url.path] else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class ClaudeWebFetchTests: XCTestCase {
    private var saved: URLSession!

    override func setUp() {
        saved = ClaudeWeb.session
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [StubProtocol.self]
        ClaudeWeb.session = URLSession(configuration: c)
    }

    override func tearDown() {
        ClaudeWeb.session = saved
        StubProtocol.routes = [:]
    }

    func testTheKnownOrganizationIsAskedFirst() async {
        StubProtocol.routes = ["/api/organizations/org-1/usage": (200, #"{"five_hour":{}}"#)]
        let r = await ClaudeWeb.fetch(key: "k", org: "org-1")
        XCTAssertEqual(r.body, #"{"five_hour":{}}"#)
        XCTAssertNil(r.error)
    }

    func testOtherwiseEachOrganizationIsTriedUntilOneHasWindows() async {
        StubProtocol.routes = [
            "/api/organizations": (200, #"[{"uuid":"a"},{"uuid":"b"}]"#),
            "/api/organizations/a/usage": (200, "{}"),
            "/api/organizations/b/usage": (200, #"{"five_hour":{}}"#),
        ]
        let r = await ClaudeWeb.fetch(key: "k")
        XCTAssertEqual(r.body, #"{"five_hour":{}}"#)
    }

    func testEachFailureSaysWhy() async {
        let none = await ClaudeWeb.fetch(key: "k")
        XCTAssertEqual(none.error, "Could not reach claude.ai")
        StubProtocol.routes = ["/api/organizations": (401, "")]
        let expired = await ClaudeWeb.fetch(key: "k")
        XCTAssertEqual(expired.error, "Session key expired or not accepted")
        StubProtocol.routes = ["/api/organizations": (500, "")]
        let broken = await ClaudeWeb.fetch(key: "k")
        XCTAssertEqual(broken.error, "claude.ai answered 500")
        StubProtocol.routes = ["/api/organizations": (200, #"[{"uuid":"a"}]"#)]
        let empty = await ClaudeWeb.fetch(key: "k")
        XCTAssertEqual(empty.error, "No usage limits on this account")
        XCTAssertNil(empty.body)
    }
}

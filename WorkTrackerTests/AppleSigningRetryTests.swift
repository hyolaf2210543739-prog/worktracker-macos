import Foundation
import XCTest
@testable import AltSign

final class AppleSigningRetryTests: XCTestCase {
    func testRetryAfterSupportsDelayAndHTTPDate() {
        let now = Date(timeIntervalSince1970: 1_446_338_935) // Sun, 01 Nov 2015 00:48:55 GMT
        XCTAssertEqual(ALTAuthenticationRetryPolicy.retryAfterSeconds("12", now: now), 12)
        XCTAssertEqual(ALTAuthenticationRetryPolicy.retryAfterSeconds("Sun, 01 Nov 2015 00:49:05 GMT", now: now), 10)
        XCTAssertNil(ALTAuthenticationRetryPolicy.retryAfterSeconds("invalid", now: now))
    }

    func testInitial503UsesBackoffAndRespectsServerDelay() {
        let policy = ALTAuthenticationRetryPolicy.self
        XCTAssertEqual(policy.delay(stage: .signIn, statusCode: 503, retryAfterSeconds: nil,
                                    attempt: 1, remainingWait: 20), 2)
        XCTAssertEqual(policy.delay(stage: .lookup, statusCode: 503, retryAfterSeconds: 10,
                                    attempt: 0, remainingWait: 20), 10)
        XCTAssertNil(policy.delay(stage: .signIn, statusCode: 503, retryAfterSeconds: 60,
                                  attempt: 0, remainingWait: 20))
        XCTAssertNil(policy.delay(stage: .signIn, statusCode: 503, retryAfterSeconds: nil,
                                  attempt: 4, remainingWait: 20))
    }

    func testRateLimitAndLaterAuthenticationRequestsAreNotReplayed() {
        let policy = ALTAuthenticationRetryPolicy.self
        XCTAssertNil(policy.delay(stage: .signIn, statusCode: 429, retryAfterSeconds: 2,
                                  attempt: 0, remainingWait: 20))
        XCTAssertNil(policy.delay(stage: .signIn, statusCode: 403, retryAfterSeconds: nil,
                                  attempt: 0, remainingWait: 20))
        XCTAssertNil(policy.delay(stage: .passwordProof, statusCode: 503, retryAfterSeconds: nil,
                                  attempt: 0, remainingWait: 20))
        XCTAssertNil(policy.delay(stage: .developerToken, statusCode: 503, retryAfterSeconds: nil,
                                  attempt: 0, remainingWait: 20))
    }

    func testOnlyPasswordProof503CanRestartTheHandshake() throws {
        let url = try XCTUnwrap(URL(string: "https://example.invalid/"))
        func failure(stage: ALTAuthenticationHTTPError.Stage, status: Int, retryAfter: String? = nil) throws -> ALTAuthenticationHTTPError {
            let headers = retryAfter.map { ["Retry-After": $0] }
            let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers))
            return ALTAuthenticationHTTPError(stage: stage, response: response)
        }

        let policy = ALTAuthenticationRetryPolicy.self
        XCTAssertEqual(policy.passwordProofRestartDelay(for: try failure(stage: .passwordProof, status: 503)), 2)
        XCTAssertEqual(policy.passwordProofRestartDelay(for: try failure(stage: .passwordProof, status: 503, retryAfter: "12")), 12)
        XCTAssertNil(policy.passwordProofRestartDelay(for: try failure(stage: .passwordProof, status: 503, retryAfter: "60")))
        XCTAssertNil(policy.passwordProofRestartDelay(for: try failure(stage: .passwordProof, status: 403)))
        XCTAssertNil(policy.passwordProofRestartDelay(for: try failure(stage: .passwordProof, status: 429)))
        XCTAssertNil(policy.passwordProofRestartDelay(for: try failure(stage: .developerToken, status: 503)))
    }
}

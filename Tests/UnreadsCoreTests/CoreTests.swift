import Foundation
import XCTest
@testable import UnreadsCore

final class CoreTests: XCTestCase {
    private func thread(_ type: String, _ path: String?, comment: String? = nil) throws -> NotificationThread {
        func json(_ p: String?) -> String { p.map { "\"https://api.github.com/repos/a/b/\($0)\"" } ?? "null" }
        let text = """
        {"id":"7","unread":true,"reason":"mention","updated_at":"2026-12-22T10:00:00Z",
         "subject":{"title":"T","url":\(json(path)),"latest_comment_url":\(json(comment)),"type":"\(type)"},
         "repository":{"full_name":"a/b","html_url":"https://github.com/a/b"}}
        """
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(NotificationThread.self, from: Data(text.utf8))
    }

    func testURLs() throws {
        let cases: [(String, String?, String?, String)] = [
            ("PullRequest", "pulls/12", "issues/comments/99", "/pull/12#issuecomment-99"),
            ("PullRequest", "pulls/12", "pulls/12", "/pull/12"),
            ("Issue", "issues/3", nil, "/issues/3"),
            ("Commit", "commits/abc", nil, "/commit/abc"),
            ("Release", "releases/55", nil, "/releases"),
            ("CheckSuite", nil, nil, "/actions"),
            ("Discussion", nil, nil, "/discussions"),
            ("RepositoryInvitation", nil, nil, "/invitations"),
        ]
        for (type, path, comment, expected) in cases {
            let url = try thread(type, path, comment: comment).webURL(viewerID: nil)
            XCTAssertEqual(url.absoluteString, "https://github.com/a/b" + expected)
        }
        let url = try thread("Issue", "issues/3").webURL(viewerID: 1)
        XCTAssertTrue(url.absoluteString.contains("notification_referrer_id=MDE4"))
    }

    func testSubtitle() throws {
        XCTAssertEqual(try thread("Issue", "issues/3").subtitle, "#3 · a/b · Mentioned")
        XCTAssertEqual(try thread("CheckSuite", nil).subtitle, "a/b · Mentioned")
    }

    func testNextPage() {
        let link = "<https://api.github.com/x?page=1>; rel=\"prev\", <https://api.github.com/x?page=3>; rel=\"next\""
        XCTAssertEqual(GitHubClient.nextPage(link)?.absoluteString, "https://api.github.com/x?page=3")
        XCTAssertNil(GitHubClient.nextPage(nil))
    }
}

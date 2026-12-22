// Icon rules, reason labels and URL rewriting are ported from the Raycast GitHub
// extension (MIT, see LICENSE-raycast-extensions).
import Foundation

public struct NotificationThread: Decodable, Equatable, Sendable {
    public struct Subject: Decodable, Equatable, Sendable {
        public let title: String
        public let url: URL?
        public let latestCommentUrl: URL?
        public let type: String
    }
    public struct Repository: Decodable, Equatable, Sendable {
        public let fullName: String
        public let htmlUrl: URL
    }

    public let id: String
    public let reason: String
    public let updatedAt: String // ISO 8601 UTC, so string order is time order
    public let subject: Subject
    public let repository: Repository

    public var numberTag: String? {
        guard ["Issue", "PullRequest"].contains(subject.type), let url = subject.url else { return nil }
        return "#\(url.lastPathComponent)"
    }

    public var reasonLabel: String {
        switch reason {
        case "assign": return "Assigned"
        case "author": return "Author"
        case "comment": return "Commented"
        case "ci_activity": return "CI Activity"
        case "invitation": return "Invited"
        case "manual": return "Subscribed"
        case "mention": return "Mentioned"
        case "review_requested": return "Review Requested"
        case "security_alert": return "Security Alert"
        case "state_change": return "Changed"
        case "subscribed": return "Watching"
        case "team_mention": return "Team Mentioned"
        default: return ""
        }
    }

    public var subtitle: String {
        [numberTag, repository.fullName, reasonLabel].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// The github.com page for this notification. Discussions need a lookup, so
    /// this returns the repository's discussion list for them.
    public func webURL(viewerID: Int?) -> URL {
        let repo = repository.htmlUrl.absoluteString
        var page = repo
        var fragment: String?

        if let api = subject.url, api.path.hasPrefix("/repos/") {
            // /repos/{owner}/{repo}/{kind}/{ref}
            let parts = api.path.split(separator: "/").map(String.init)
            if parts.count >= 5 {
                let ref = parts[4...].joined(separator: "/")
                switch parts[3] {
                case "pulls": page = "\(repo)/pull/\(ref)"
                case "commits": page = "\(repo)/commit/\(ref)"
                case "releases": page = "\(repo)/releases" // API only gives a numeric id
                default: page = "\(repo)/\(parts[3])/\(ref)"
                }
            }
            if let comment = subject.latestCommentUrl, comment.path.contains("/issues/comments/") {
                fragment = "issuecomment-\(comment.lastPathComponent)"
            }
        } else {
            switch subject.type {
            case "CheckSuite": page = "\(repo)/actions"
            case "Discussion": page = "\(repo)/discussions"
            case "RepositoryInvitation": return URL(string: "\(repo)/invitations") ?? repository.htmlUrl
            case "RepositoryVulnerabilityAlert": page = "\(repo)/security/dependabot"
            default: break
            }
        }
        return addReferrer(to: URL(string: page) ?? repository.htmlUrl, viewerID: viewerID, fragment: fragment)
    }

    /// Makes GitHub show its Done / Unsubscribe bar on the page that opens.
    public func addReferrer(to url: URL, viewerID: Int?, fragment: String? = nil) -> URL {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        if let viewerID {
            let raw = Data("018:NotificationThread\(id):\(viewerID)".utf8).base64EncodedString()
            parts.queryItems = [URLQueryItem(name: "notification_referrer_id", value: raw)]
        }
        if let fragment { parts.fragment = fragment }
        return parts.url ?? url
    }
}

public struct StatusIcon: Equatable, Sendable {
    public enum Tint: Sendable { case green, purple, red, blue, gray, plain }
    public let asset: String
    public let tint: Tint
    public let label: String

    public init(_ asset: String, _ tint: Tint, _ label: String) {
        self.asset = asset
        self.tint = tint
        self.label = label
    }
}

struct SubjectState: Decodable {
    let state: String
    let merged: Bool?
    let draft: Bool?
    let stateReason: String?

    func icon(isPullRequest: Bool) -> StatusIcon {
        if isPullRequest {
            if merged == true { return StatusIcon("pull-request-merged", .purple, "Merged") }
            if state == "closed" { return StatusIcon("pull-request-closed", .red, "Closed") }
            if draft == true { return StatusIcon("pull-request-draft", .gray, "Draft") }
            return StatusIcon("pull-request-open", .green, "Open")
        }
        guard state == "closed" else { return StatusIcon("issue-open", .green, "Open") }
        return stateReason == "not_planned"
            ? StatusIcon("skip", .gray, "Closed as not planned")
            : StatusIcon("issue-closed", .purple, "Closed")
    }
}

extension NotificationThread {
    /// The icon that can be worked out without another request.
    public var basicIcon: StatusIcon {
        switch subject.type {
        case "PullRequest": return StatusIcon("pull-request-open", .gray, "Pull request")
        case "Issue": return StatusIcon("issue-open", .gray, "Issue")
        case "Commit": return StatusIcon("commit", .plain, "Commit")
        case "Release": return StatusIcon("tag", .blue, "Release")
        case "Discussion": return StatusIcon("comment-discussion", .plain, "Discussion")
        case "RepositoryInvitation": return StatusIcon("mail", .plain, "Repository invitation")
        case "RepositoryVulnerabilityAlert": return StatusIcon("alert", .plain, "Vulnerability alert")
        case "CheckSuite":
            let title = subject.title.lowercased()
            if title.contains("succeeded") { return StatusIcon("sync", .green, "Workflow succeeded") }
            if title.contains("failed") { return StatusIcon("sync", .red, "Workflow failed") }
            return StatusIcon("sync", .gray, "Workflow run")
        default: return StatusIcon("inbox", .plain, subject.type)
        }
    }
}

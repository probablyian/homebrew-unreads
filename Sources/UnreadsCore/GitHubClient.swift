import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct GitHubError: LocalizedError {
    public let errorDescription: String?
    /// Set when the item itself can't be read, so asking again won't help.
    let isPermanent: Bool
    init(_ message: String, isPermanent: Bool = false) {
        errorDescription = message
        self.isPermanent = isPermanent
    }
}

public actor GitHubClient {
    public typealias TokenProvider = @Sendable () throws -> String

    private let api: URL
    private let session: URLSession
    private let tokenProvider: TokenProvider
    private let decoder: JSONDecoder
    private var token: String?
    private var viewerID: Int?
    private var lastModified: String?
    private var iconCache: [String: StatusIcon] = [:]

    /// Seconds GitHub asks clients to wait between polls.
    public private(set) var pollInterval: Double = 60

    public init(
        api: URL = URL(string: "https://api.github.com")!,
        tokenProvider: @escaping TokenProvider = GitHubCLI.token
    ) {
        self.api = api
        self.tokenProvider = tokenProvider
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil // conditional requests are handled here
        config.httpCookieStorage = nil
        config.httpMaximumConnectionsPerHost = 1
        config.timeoutIntervalForRequest = 20
        session = URLSession(configuration: config)
        decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
    }

    /// All unread notifications, or nil when nothing changed since the last call.
    public func unread(force: Bool = false) async throws -> [NotificationThread]? {
        var threads: [NotificationThread] = []
        var next: URL? = URL(string: api.absoluteString + "/notifications?per_page=50")
        var modified: String?
        var isFirst = true

        while let url = next {
            var headers: [String: String] = [:]
            if isFirst, !force, let lastModified { headers["If-Modified-Since"] = lastModified }
            let (data, response) = try await send("GET", url, headers: headers)
            if isFirst {
                if let seconds = response.value(forHTTPHeaderField: "X-Poll-Interval").flatMap(Double.init) {
                    pollInterval = max(60, seconds)
                }
                if response.statusCode == 304 { return nil }
                modified = response.value(forHTTPHeaderField: "Last-Modified")
                isFirst = false
            }
            threads += try decoder.decode([NotificationThread].self, from: data)
            next = Self.nextPage(response.value(forHTTPHeaderField: "Link"))
        }
        lastModified = modified // only once every page has loaded
        return threads
    }

    public func markRead(_ id: String) async throws {
        _ = try await send("PATCH", api.appendingPathComponent("notifications/threads/\(id)"))
    }

    /// Marks everything up to `date` as read, so anything newer stays unread.
    public func markAllRead(upTo date: Date) async throws {
        let body = ["last_read_at": ISO8601DateFormatter().string(from: date)]
        _ = try await send("PUT", api.appendingPathComponent("notifications"), body: JSONEncoder().encode(body))
    }

    /// PRs and issues cost one request each, cached until the thread changes.
    public func icon(for thread: NotificationThread) async -> StatusIcon {
        let isPullRequest = thread.subject.type == "PullRequest"
        guard isPullRequest || thread.subject.type == "Issue", let url = thread.subject.url else {
            return thread.basicIcon
        }
        let key = "\(thread.id)@\(thread.updatedAt)"
        if let cached = iconCache[key] { return cached }
        let icon: StatusIcon
        do {
            let (data, _) = try await send("GET", url)
            icon = try decoder.decode(SubjectState.self, from: data).icon(isPullRequest: isPullRequest)
        } catch let error as GitHubError where error.isPermanent {
            icon = thread.basicIcon // cache it, or every poll would ask again
        } catch {
            return thread.basicIcon
        }
        if iconCache.count > 100 { iconCache.removeAll() }
        iconCache[key] = icon
        return icon
    }

    public func webURL(for thread: NotificationThread) async -> URL {
        if viewerID == nil {
            struct Viewer: Decodable { let id: Int }
            if let (data, _) = try? await send("GET", api.appendingPathComponent("user")) {
                viewerID = (try? decoder.decode(Viewer.self, from: data))?.id
            }
        }
        if thread.subject.type == "Discussion", let url = try? await discussionURL(thread) {
            return thread.addReferrer(to: url, viewerID: viewerID)
        }
        return thread.webURL(viewerID: viewerID)
    }

    /// The REST payload has no discussion number, so search for it by title.
    private func discussionURL(_ thread: NotificationThread) async throws -> URL? {
        struct Request: Encodable { let query: String; let variables: [String: String] }
        struct Response: Decodable {
            struct Payload: Decodable { let search: Search }
            struct Search: Decodable { let nodes: [Node] }
            struct Node: Decodable { let url: URL? }
            let data: Payload?
        }
        let request = Request(
            query: "query($q:String!){search(query:$q,type:DISCUSSION,first:1){nodes{... on Discussion{url}}}}",
            variables: ["q": "repo:\(thread.repository.fullName) updated:>=\(thread.updatedAt.prefix(10)) in:title \(thread.subject.title)"]
        )
        let (data, _) = try await send("POST", api.appendingPathComponent("graphql"), body: JSONEncoder().encode(request))
        return try decoder.decode(Response.self, from: data).data?.search.nodes.first?.url
    }

    private func send(
        _ method: String, _ url: URL, headers: [String: String] = [:], body: Data? = nil, retry: Bool = true
    ) async throws -> (Data, HTTPURLResponse) {
        // URLs come back in API payloads; never send the token anywhere else.
        guard url.absoluteURL.host == api.host, url.absoluteURL.scheme == api.scheme else {
            throw GitHubError("Unexpected API host")
        }
        let current: String
        if let token { current = token } else {
            current = try tokenProvider()
            token = current
        }
        var request = URLRequest(url: url.absoluteURL)
        request.httpMethod = method
        request.httpBody = body
        request.setValue("Bearer \(current)", forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Unreads", forHTTPHeaderField: "User-Agent")
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }

        let (data, raw) = try await session.data(for: request)
        guard let response = raw as? HTTPURLResponse else { throw GitHubError("Invalid response") }
        switch response.statusCode {
        case 200..<300, 304:
            return (data, response)
        case 401:
            token = nil // may have been rotated by gh
            if retry { return try await send(method, url, headers: headers, body: body, retry: false) }
            throw GitHubError("GitHub rejected the token. Run: gh auth login")
        case 403 where url.path.hasPrefix("/notifications") && response.value(forHTTPHeaderField: "X-RateLimit-Remaining") != "0":
            throw GitHubError("No access. Run: gh auth refresh -s notifications")
        case 403 where response.value(forHTTPHeaderField: "X-RateLimit-Remaining") != "0"
            && response.value(forHTTPHeaderField: "Retry-After") == nil:
            throw GitHubError("GitHub denied access", isPermanent: true)
        case 403, 429:
            throw GitHubError("Rate limited by GitHub")
        case 404, 410:
            throw GitHubError("Not found on GitHub", isPermanent: true)
        default:
            throw GitHubError("GitHub returned \(response.statusCode)")
        }
    }

    static func nextPage(_ link: String?) -> URL? {
        for part in (link ?? "").split(separator: ",") where part.contains("rel=\"next\"") {
            guard let start = part.firstIndex(of: "<"), let end = part.firstIndex(of: ">") else { continue }
            return URL(string: String(part[part.index(after: start)..<end]))
        }
        return nil
    }
}

/// Borrows the GitHub CLI's login, so the app never stores a token itself.
public enum GitHubCLI {
    @Sendable public static func token() throws -> String {
        let home = NSHomeDirectory()
        let known = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh", "/opt/local/bin/gh", "\(home)/.local/bin/gh"]
        let process = Process()
        if let gh = known.first(where: FileManager.default.isExecutableFile(atPath:)) {
            process.executableURL = URL(fileURLWithPath: gh)
            process.arguments = ["auth", "token", "--hostname", "github.com"]
        } else {
            // Installed somewhere else: let the login shell find it.
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            process.arguments = ["-lc", "gh auth token --hostname github.com"]
        }
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let token = String(decoding: data, as: UTF8.self)
            .split(whereSeparator: \.isNewline).last.map(String.init) ?? ""
        guard process.terminationStatus == 0, !token.isEmpty else {
            throw GitHubError("Not signed in. Run: gh auth login")
        }
        return token
    }
}

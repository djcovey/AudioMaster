import Foundation

public struct Song: Equatable, Identifiable, Sendable {
    /// YouTube's ID for the song.
    public let id: String
    public let title: String
    public let artist: String
    public let artwork: URL?
    public init(id: String, title: String, artist: String, artwork: URL? = nil) {
        self.id = id; self.title = title; self.artist = artist; self.artwork = artwork
    }
}

public protocol SongFinder: Sendable {
    func search(_ words: String) async throws -> [Song]
    /// A temporary YouTube playlist holding just this song. The WiiM only plays playlists, not single songs.
    func playlist(for song: Song) async throws -> String
}

/// Google's official YouTube search, using the owner's own free key.
struct YouTubeFinder: SongFinder {
    let key: String
    var searchBase = "https://www.googleapis.com"
    var listBase = "https://www.youtube.com"

    func search(_ words: String) async throws -> [Song] {
        var url = URLComponents(string: searchBase + "/youtube/v3/search")!
        url.queryItems = [.init(name: "part", value: "snippet"), .init(name: "type", value: "video"),
                          .init(name: "videoCategoryId", value: "10"), .init(name: "maxResults", value: "8"),
                          .init(name: "q", value: words), .init(name: "key", value: key)]
        url.percentEncodedQuery = url.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        let data: Data, response: URLResponse
        do { (data, response) = try await Self.session.data(from: url.url!) } catch { throw DeviceError.refused("Couldn't reach YouTube search") }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw DeviceError.refused(Self.explain(data)) }
        return try Self.parse(data)
    }

    func playlist(for song: Song) async throws -> String {
        var next = URL(string: "\(listBase)/watch_videos?video_ids=\(song.id)")
        for _ in 1...4 {
            guard let url = next else { break }
            var request = URLRequest(url: url)
            // The phone version of the site skips the playlist.
            request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)", forHTTPHeaderField: "User-Agent")
            guard let (_, response) = try? await Self.session.data(for: request, delegate: StopRedirects()),
                  let place = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Location") else { break }
            next = URL(string: place, relativeTo: url)?.absoluteURL
            if let next, let list = Self.listID(next) { return list }
        }
        throw DeviceError.refused("YouTube didn't return that song")
    }

    static func listID(_ url: URL) -> String? {
        let list = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "list" }?.value
        guard let list, !list.isEmpty, list.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else { return nil }
        return list
    }

    static func parse(_ data: Data) throws -> [Song] {
        struct Reply: Decodable {
            struct Item: Decodable {
                struct ID: Decodable { let videoId: String? }
                struct Snippet: Decodable {
                    struct Image: Decodable { let url: String }
                    let title: String; let channelTitle: String; let thumbnails: [String: Image]?
                }
                let id: ID; let snippet: Snippet
            }
            let items: [Item]
        }
        return try decode(Reply.self, data).items.compactMap {
            guard let id = $0.id.videoId, id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else { return nil }
            // Official audio lives on channels called "Artist - Topic".
            let artist = plainText($0.snippet.channelTitle).replacingOccurrences(of: " - Topic", with: "")
            return Song(id: id, title: plainText($0.snippet.title), artist: artist,
                        artwork: ($0.snippet.thumbnails?["medium"] ?? $0.snippet.thumbnails?["default"]).flatMap { URL(string: $0.url) })
        }
    }

    static func explain(_ data: Data) -> String {
        let text = String(decoding: data, as: UTF8.self)
        if text.contains("quotaExceeded") { return "You've used today's free YouTube searches. They reset overnight." }
        if text.contains("API_KEY_INVALID") || text.contains("API key not valid") { return "Google didn't accept the search key. Check it in Settings." }
        if text.contains("accessNotConfigured") || text.contains("SERVICE_DISABLED") || text.contains("API_KEY_SERVICE_BLOCKED") {
            return "The search key isn't allowed to use YouTube Data API v3. Turn that on in Google Cloud."
        }
        return "YouTube search failed"
    }

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 10
        return URLSession(configuration: c)
    }()

    private final class StopRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? { nil }
    }
}

/// Turns "Stumblin&apos; In" into "Stumblin' In".
func plainText(_ text: String) -> String {
    var t = text
    for (code, mark) in [("&apos;", "'"), ("&#39;", "'"), ("&quot;", "\""), ("&lt;", "<"), ("&gt;", ">"), ("&amp;", "&")] {
        t = t.replacingOccurrences(of: code, with: mark)
    }
    return t
}

func xmlEscape(_ text: String) -> String {
    text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
        .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
}

/// The WiiM's own queue. It loads the playlist itself, using the YouTube Music login saved on the WiiM.
struct WiiMQueue: Sendable {
    let http: LocalHTTP

    func play(playlist: String, name: String) async throws {
        try await call("CreateQueue", "<QueueContext>\(xmlEscape(Self.context(playlist: playlist, name: name)))</QueueContext>")
        try await call("PlayQueueWithIndex", "<QueueName>\(xmlEscape(name))</QueueName><Index>1</Index>")
    }

    func contains(_ song: Song) async throws -> Bool {
        try await call("BrowseQueue", "<QueueName>CurrentQueue</QueueName>").contains("tracks/\(song.id)")
    }

    static func context(playlist: String, name: String) -> String {
        "<?xml version=\"1.0\"?><PlayList><ListName>\(xmlEscape(name))</ListName><ListInfo><QueueVersion>2.0</QueueVersion>"
            + "<SourceName>YouTubeMusic</SourceName><PicUrl></PicUrl><ContentType>songlist</ContentType>"
            + "<SearchUrl>https://youtubemediaconnect.googleapis.com/v1/playlists/\(playlist):loadItems?pageSize=50</SearchUrl>"
            + "<TotalNumber>0</TotalNumber><TrackNumber>0</TrackNumber><LastPlayIndex>1</LastPlayIndex></ListInfo><Tracks></Tracks></PlayList>"
    }

    @discardableResult
    private func call(_ action: String, _ arguments: String) async throws -> String {
        let service = "urn:schemas-wiimu-com:service:PlayQueue:1"
        let body = "<?xml version=\"1.0\"?><s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\" "
            + "s:encodingStyle=\"http://schemas.xmlsoap.org/soap/encoding/\"><s:Body><u:\(action) xmlns:u=\"\(service)\">"
            + "\(arguments)</u:\(action)></s:Body></s:Envelope>"
        let data = try await http.call("/upnp/control/PlayQueue1", method: "POST", body: body,
                                       headers: ["SOAPACTION": "\"\(service)#\(action)\"", "Content-Type": "text/xml; charset=\"utf-8\""])
        return String(decoding: data, as: UTF8.self)
    }
}

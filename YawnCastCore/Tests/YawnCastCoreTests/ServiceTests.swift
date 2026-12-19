import Foundation
import Testing
@testable import YawnCastCore

func fixture(_ name: String) throws -> Data {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures"))
    return try Data(contentsOf: url)
}

let feedURL = URL(string: "https://feeds.example.com/quiet")!

@Suite("RSSParser fixtures")
struct RSSParserTests {
    @Test func standardFeed() throws {
        let feed = try RSSParser.parse(fixture("standard.xml"), feedURL: feedURL)
        #expect(feed.show.title == "Quiet Hours")
        #expect(feed.show.author == "Fixture Studio")
        #expect(feed.show.summary == "Slow conversations for late nights & early mornings.")
        #expect(feed.show.artworkURL?.absoluteString == "https://example.com/art.jpg")
        #expect(feed.episodes.map(\.id) == ["qh-002", "qh-001"])
        let two = feed.episodes[0]
        #expect(two.duration == 3723)
        #expect(two.audioURL.absoluteString == "https://cdn.example.com/qh-002.mp3")
        #expect(two.published == Date(timeIntervalSince1970: 1728421200))
        #expect(two.artworkURL?.absoluteString == "https://example.com/art.jpg")
        let one = feed.episodes[1]
        #expect(one.duration == 2723)
        #expect(one.published != nil)
        #expect(one.artworkURL?.absoluteString == "https://example.com/ep1.jpg")
        #expect(one.showTitle == "Quiet Hours")
    }

    @Test func messyFeedSkipsUnplayableAndToleratesBadFields() throws {
        let feed = try RSSParser.parse(fixture("messy.xml"), feedURL: feedURL)
        #expect(feed.show.title == "Messy Feed")
        #expect(feed.show.artworkURL == nil)
        let ids = feed.episodes.map(\.id)
        // Newest dated first; undated last in feed order.
        #expect(ids == ["m-4", "https://cdn.example.com/m-1.mp3", "m-2"])
        let noGuid = feed.episodes[1]
        #expect(noGuid.duration == 2730)
        #expect(noGuid.published != nil)
        let garbage = feed.episodes[2]
        #expect(garbage.duration == nil)
        #expect(garbage.published == nil)
        #expect(garbage.audioURL.absoluteString == "https://cdn.example.com/m-2.mp3")
        #expect(feed.episodes[0].title == "Untitled episode")
    }

    @Test func malformedXMLThrows() throws {
        #expect(throws: FeedError.self) { try RSSParser.parse(fixture("malformed.xml"), feedURL: feedURL) }
    }

    @Test func nonRSSDocumentThrows() throws {
        #expect(throws: FeedError.self) { try RSSParser.parse(fixture("not-rss.html"), feedURL: feedURL) }
        #expect(throws: FeedError.self) { try RSSParser.parse(Data(), feedURL: feedURL) }
    }

    @Test("Duration formats", arguments: [
        ("1:02:03", 3723.0), ("45:30", 2730.0), ("2723", 2723.0), ("90.5", 90.5), (" 05:00 ", 300.0),
    ])
    func durations(raw: String, expected: Double) {
        #expect(RSSDuration.parse(raw) == expected)
    }

    @Test("Bad durations are unknown", arguments: ["", "0", "abc", "1:2:3:4", "-5", "1:-2", "1e308:00", "1e25", "9223372036854775808"])
    func badDurations(raw: String) {
        #expect(RSSDuration.parse(raw) == nil)
    }

    @Test func htmlStripping() {
        #expect(HTMLText.plain("<p>A &amp; B</p><p>C</p>") == "A & B\n\nC")
        #expect(HTMLText.plain("Hi<br/>there") == "Hi\nthere")
    }

    @Test func entitiesDecodeInAFixedOrder() {
        #expect(HTMLText.plain("&amp;lt;b&amp;gt;") == "&lt;b&gt;")
        #expect(HTMLText.plain("Wait&#8230; &#x2026; &#38;lt; &#39;ok&#39;") == "Wait\u{2026} \u{2026} &lt; 'ok'")
        #expect(HTMLText.plain("&#38;amp; a&#0;b") == "&amp; ab")
        #expect(HTMLText.plain("&#99999999999; &#xD800;") == "&#99999999999; &#xD800;")
    }

    @Test func nextPageOnlyFollowsWebLinks() throws {
        func next(_ href: String) throws -> URL? {
            let xml = #"<rss version="2.0" xmlns:atom="http://www.w3.org/2005/Atom"><channel><title>T</title><atom:link rel="next" href="\#(href)"/></channel></rss>"#
            return try RSSParser.parse(Data(xml.utf8), feedURL: URL(string: "https://example.com/feed.xml")!).nextPageURL
        }
        #expect(try next("file:///etc/hosts") == nil)
        #expect(try next("ftp://example.com/p2") == nil)
        #expect(try next("/feed.xml?page=2")?.absoluteString == "https://example.com/feed.xml?page=2")
        #expect(try next("http://example.com/p2")?.scheme == "http")
    }
}

@Suite("Network services (iTunes Search, feeds)", .serialized)
struct NetworkServiceTests {
    @Test func decodeDropsMissingFeedsAndDeduplicates() throws {
        let results = try ITunesDirectory.decode(fixture("itunes-search.json"))
        // 101 dup id dropped; 102 same canonical feed as 101 dropped; 103 has no feed.
        #expect(results.map(\.directoryID) == [101, 104])
        #expect(results[0].artworkURL?.absoluteString == "https://example.com/600.jpg")
        #expect(results[1].artworkURL?.absoluteString == "https://example.com/m100.jpg")
        #expect(results[0].show.directoryID == 101)
    }

    @Test func badJSONIsBadResponse() {
        #expect(throws: DirectoryError.badResponse) { try ITunesDirectory.decode(Data("nope".utf8)) }
    }

    @Test func searchURLIsEncoded() throws {
        let url = try #require(ITunesDirectory(country: "US").searchURL(for: "night & day"))
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        #expect(items.contains(URLQueryItem(name: "term", value: "night & day")))
        #expect(items.contains(URLQueryItem(name: "media", value: "podcast")))
        #expect(url.absoluteString.contains("night%20%26%20day"))
    }

    @Test func emptyTermMakesNoRequest() async throws {
        let results = try await ITunesDirectory(session: .stubbed).search("   ")
        #expect(results.isEmpty)
    }

    @Test func httpErrorsMap() async throws {
        StubURLProtocol.respond(status: 429, body: Data())
        await #expect(throws: DirectoryError.rateLimited) { try await ITunesDirectory(session: .stubbed).search("x") }
        StubURLProtocol.respond(status: 500, body: Data())
        await #expect(throws: DirectoryError.http(status: 500)) { try await ITunesDirectory(session: .stubbed).search("x") }
        StubURLProtocol.respond(status: 200, body: try fixture("itunes-search.json"))
        let results = try await ITunesDirectory(session: .stubbed).search("quiet")
        #expect(results.count == 2)
    }

    @Test func feedURLKeys() {
        #expect(FeedURL.key(URL(string: "https://Feeds.Example.com/quiet/")!) == FeedURL.key(URL(string: "http://feeds.example.com/quiet")!))
        #expect(FeedURL.key(URL(string: "https://a.com/x#frag")!) == FeedURL.key(URL(string: "https://a.com/x")!))
        #expect(FeedURL.key(URL(string: "https://a.com/x?id=1")!) != FeedURL.key(URL(string: "https://a.com/x?id=2")!))
    }

    static func page(_ ids: [Int], next: String?) -> Data {
        let link = next.map { #"<atom:link rel="next" href="\#($0)"/>"# } ?? ""
        let items = ids.map { i in
            "<item><title>E\(i)</title><guid>e\(i)</guid><pubDate>\(i < 100 ? "Mon, 0\(i % 9 + 1) Jan 2018 10:00:00 +0000" : "Tue, 01 Oct 2024 10:00:00 +0000")</pubDate><enclosure url=\"https://cdn.example.com/\(i).mp3\" type=\"audio/mpeg\"/></item>"
        }.joined()
        return Data(#"<?xml version="1.0"?><rss version="2.0" xmlns:atom="http://www.w3.org/2005/Atom"><channel><title>Paged</title>\#(link)\#(items)</channel></rss>"#.utf8)
    }

    @Test func pagedFeedFollowsNextLinksAndStopsOnLoops() async throws {
        StubURLProtocol.respond(status: 404, body: Data())
        StubURLProtocol.route([
            "https://feeds.example.com/quiet": (200, Self.page([101, 102], next: "/quiet?page=2")),
            "https://feeds.example.com/quiet?page=2": (200, Self.page([3, 4], next: "https://feeds.example.com/quiet?page=3")),
            "https://feeds.example.com/quiet?page=3": (200, Self.page([1, 2], next: "https://feeds.example.com/quiet")), // loops back
        ])
        let feed = try await HTTPFeedService(session: .stubbed).fetch(feedURL)
        #expect(Set(feed.episodes.map(\.id)) == ["e101", "e102", "e1", "e2", "e3", "e4"])
        #expect(feed.episodes.first?.id.hasPrefix("e10") == true, "newest first across pages")
        #expect(feed.nextPageURL == nil)
    }

    @Test func firstPageOnlySaysMoreRemain() async throws {
        StubURLProtocol.respond(status: 404, body: Data())
        StubURLProtocol.route([
            "https://feeds.example.com/quiet": (200, Self.page([101, 102], next: "/quiet?page=2")),
            "https://feeds.example.com/quiet?page=2": (200, Self.page([3, 4], next: nil)),
        ])
        let first = try await HTTPFeedService(session: .stubbed).fetch(feedURL, maxPages: 1)
        #expect(first.episodes.map(\.id) == ["e101", "e102"])
        #expect(first.nextPageURL?.absoluteString == "https://feeds.example.com/quiet?page=2")
        let all = try await HTTPFeedService(session: .stubbed).fetch(feedURL)
        #expect(all.episodes.count == 4)
        #expect(all.nextPageURL == nil)
    }

    @Test func pagedFeedKeepsFirstPageWhenALaterPageFails() async throws {
        StubURLProtocol.respond(status: 500, body: Data())
        StubURLProtocol.route(["https://feeds.example.com/quiet": (200, Self.page([101], next: "/quiet?page=2"))])
        let feed = try await HTTPFeedService(session: .stubbed).fetch(feedURL)
        #expect(feed.episodes.map(\.id) == ["e101"])
    }

    @Test func plainHTTPFeedIsFetchedOverHTTPSAndKeepsItsIdentity() async throws {
        StubURLProtocol.respond(status: 404, body: Data())
        StubURLProtocol.route(["https://feeds.example.com/old": (200, try fixture("standard.xml"))])
        let published = URL(string: "http://feeds.example.com:80/old")!
        let feed = try await HTTPFeedService(session: .stubbed).fetch(published)
        #expect(feed.episodes.count == 2)
        #expect(feed.show.feedURL == published)
        #expect(URL(string: "https://example.com/a.mp3")!.httpsUpgraded.absoluteString == "https://example.com/a.mp3")
        #expect(URL(string: "HTTP://example.com:8080/a.mp3?x=1")!.httpsUpgraded.absoluteString == "https://example.com:8080/a.mp3?x=1")
    }

    @Test func unchangedFeedIsNotDownloadedAgain() async throws {
        StubURLProtocol.respond(status: 200, body: try fixture("standard.xml"))
        StubURLProtocol.lock.withLock { StubURLProtocol.headers = ["ETag": "\"v1\"", "Last-Modified": "Wed, 25 Nov 2026 10:00:00 GMT"] }
        let service = HTTPFeedService(session: .stubbed)
        let first = try await service.fetch(feedURL)
        #expect(first.etag == "\"v1\"")

        StubURLProtocol.respond(status: 304, body: Data())
        let again = try await service.fetch(feedURL, maxPages: 1, cached: first)
        #expect(again == first)
        let sent = StubURLProtocol.lock.withLock { StubURLProtocol.requests.last }
        #expect(sent?.value(forHTTPHeaderField: "If-None-Match") == "\"v1\"")
        #expect(sent?.value(forHTTPHeaderField: "If-Modified-Since") == "Wed, 25 Nov 2026 10:00:00 GMT")

        // A copy that is missing older pages can't stand in for the whole history: no validators sent.
        var partial = first
        partial.nextPageURL = URL(string: "https://feeds.example.com/quiet?page=2")
        StubURLProtocol.respond(status: 200, body: try fixture("standard.xml"))
        _ = try await service.fetch(feedURL, maxPages: HTTPFeedService.maxPages, cached: partial)
        let full = StubURLProtocol.lock.withLock { StubURLProtocol.requests.last }
        #expect(full?.value(forHTTPHeaderField: "If-None-Match") == nil)
    }

    @Test func feedFetchParsesAndMapsHTTPErrors() async throws {
        StubURLProtocol.respond(status: 404, body: Data())
        await #expect(throws: FeedError.http(status: 404)) { try await HTTPFeedService(session: .stubbed).fetch(feedURL) }
        StubURLProtocol.respond(status: 200, body: try fixture("standard.xml"))
        let feed = try await HTTPFeedService(session: .stubbed).fetch(feedURL)
        #expect(feed.episodes.count == 2)
        #expect(feed.show.feedURL == feedURL)
    }
}

@Suite("Persistence")
struct PersistenceTests {
    func tempStore() -> JSONLibraryStore {
        let dir = FileManager.default.temporaryDirectory.appending(path: "yawncast-tests-\(UUID().uuidString)")
        return JSONLibraryStore(fileURL: dir.appending(path: "library.json"))
    }

    let show = Show(feedURL: feedURL, directoryID: 1, title: "Quiet Hours", artworkURL: URL(string: "https://example.com/a.jpg"))

    @Test func missingFileIsEmpty() {
        #expect(tempStore().load() == .empty)
    }

    @Test func subscriptionsAndPositionsSurviveRelaunch() throws {
        let store = tempStore()
        var snapshot = store.load()
        snapshot.subscribe(show)
        snapshot.subscribe(show) // idempotent
        snapshot.positions["qh-001"] = PlaybackPosition(seconds: 1234.5, duration: 2723, updatedAt: Date(timeIntervalSince1970: 1_700_000_000))
        snapshot.themeID = "ember"
        try store.save(snapshot)

        let relaunched = JSONLibraryStore(fileURL: store.fileURL).load()
        #expect(relaunched == snapshot)
        #expect(relaunched.subscriptions.count == 1)
        #expect(relaunched.positions["qh-001"]?.seconds == 1234.5)
        #expect(relaunched.isSubscribed(show))
    }

    @Test func unsubscribeMatchesCanonicalFeed() throws {
        var snapshot = LibrarySnapshot()
        snapshot.subscribe(show)
        let sameShowOtherURL = Show(feedURL: URL(string: "http://FEEDS.example.com/quiet/")!, title: "Quiet Hours")
        #expect(snapshot.isSubscribed(sameShowOtherURL))
        snapshot.unsubscribe(sameShowOtherURL)
        #expect(snapshot.subscriptions.isEmpty)
    }

    @Test func corruptFileIsMovedAsideNotLost() throws {
        let store = tempStore()
        try FileManager.default.createDirectory(at: store.fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{ not json".utf8).write(to: store.fileURL)
        #expect(store.load() == .empty)
        // A second corrupt file must not erase the first one's copy.
        Thread.sleep(forTimeInterval: 0.01)
        try Data("{ also not json".utf8).write(to: store.fileURL)
        #expect(store.load() == .empty)
        let asides = try FileManager.default.contentsOfDirectory(atPath: store.fileURL.deletingLastPathComponent().path).filter { $0.hasPrefix("library.corrupt") }
        #expect(asides.count == 2)
    }

    @Test func unreadableFileIsNeverOverwritten() throws {
        let store = tempStore()
        // A folder where the file should be: it exists but can't be read as data.
        try FileManager.default.createDirectory(at: store.fileURL, withIntermediateDirectories: true)
        #expect(store.load() == .empty)
        #expect(throws: (any Error).self) { try store.save(.empty) }
        var isFolder: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: store.fileURL.path, isDirectory: &isFolder) && isFolder.boolValue)
    }

    @Test func savedSpotsAreKeptPerShow() {
        func episode(_ show: String) -> Episode {
            Episode(id: "1", showFeedURL: URL(string: "https://\(show).example.com/feed")!, showTitle: show, title: "One", audioURL: URL(string: "https://cdn.example.com/\(show)/1.mp3")!)
        }
        let a = episode("a"), b = episode("b")
        var snapshot = LibrarySnapshot()
        // A spot saved before 0.18 (id alone) still resumes, and moves to the new key on the next save.
        snapshot.positions["1"] = PlaybackPosition(seconds: 60, duration: 600)
        #expect(snapshot.position(for: a)?.seconds == 60)
        snapshot.setPosition(PlaybackPosition(seconds: 120, duration: 600), for: a)
        #expect(snapshot.positions["1"] == nil)
        #expect(snapshot.position(for: a)?.seconds == 120)
        #expect(snapshot.position(for: b) == nil, "same guid in another show is a different episode")
    }
}

@Suite("Seek math and formatting")
struct PlaybackMathTests {
    @Test func clamping() {
        #expect(SeekMath.clamp(-5, duration: 100) == 0)
        #expect(SeekMath.clamp(150, duration: 100) == 100)
        #expect(SeekMath.clamp(150, duration: nil) == 150)
        #expect(SeekMath.clamp(.nan, duration: 100) == 0)
        #expect(SeekMath.clamp(50, duration: .infinity) == 50)
        #expect(SeekMath.skip(from: 10, by: -15, duration: 100) == 0)
        #expect(SeekMath.skip(from: 95, by: 15, duration: 100) == 100)
        #expect(SeekMath.skip(from: 30, by: 15, duration: 100) == 45)
    }

    @Test func resume() {
        #expect(!SeekMath.isFinished(position: 0, duration: 10))
        #expect(!SeekMath.isFinished(position: .infinity, duration: 10))
        #expect(SeekMath.isFinished(position: 10, duration: 10))
        for seconds in [0.1, 5.0, 8.99] {
            let saved = PlaybackPosition(seconds: seconds, duration: 10)
            #expect(!SeekMath.isFinished(position: seconds, duration: 10))
            #expect(SeekMath.resumeTime(saved: saved, duration: nil) == seconds)
        }
        #expect(SeekMath.isFinished(position: 9, duration: 10))
        #expect(SeekMath.resumeTime(saved: PlaybackPosition(seconds: 9, duration: 10), duration: 10) == 0)
        #expect(!SeekMath.isFinished(position: 984, duration: 1000))
        #expect(SeekMath.isFinished(position: 985, duration: 1000))
        #expect(SeekMath.resumeTime(saved: nil, duration: 100) == 0)
        #expect(SeekMath.resumeTime(saved: PlaybackPosition(seconds: 40, duration: 100), duration: 100) == 40)
        #expect(SeekMath.resumeTime(saved: PlaybackPosition(seconds: 90, duration: 100), duration: 100) == 0)
        #expect(SeekMath.resumeTime(saved: PlaybackPosition(seconds: 40, duration: 100, completed: true), duration: 100) == 0)
        #expect(SeekMath.resumeTime(saved: PlaybackPosition(seconds: 4000, duration: nil), duration: nil) == 4000)
    }

    @Test func remaining() {
        #expect(SeekMath.remaining(position: 30, duration: 100) == 70)
        #expect(SeekMath.remaining(position: 300, duration: 100) == 0)
        #expect(SeekMath.remaining(position: 30, duration: nil) == nil)
    }

    @Test func durationCarriesRoundedMinutesIntoHours() {
        #expect(TimeFormat.duration(3569) == "59 min")
        #expect(TimeFormat.duration(3570) == "1 hr")
        #expect(TimeFormat.duration(7170) == "2 hr")
    }

    @Test func unrepresentablePlaybackTimesUseZero() {
        for seconds in [Double.infinity, .nan, .greatestFiniteMagnitude] {
            #expect(TimeFormat.clock(seconds) == "0:00")
            #expect(TimeFormat.duration(seconds) == "0 sec")
        }
    }

    @Test func formatting() {
        #expect(TimeFormat.clock(2_147_483_648 * 3600) == "2147483648:00:00")
        #expect(TimeFormat.clock(723) == "12:03")
        #expect(TimeFormat.clock(3723) == "1:02:03")
        #expect(TimeFormat.remaining(722.2) == "-12:03")
        #expect(TimeFormat.duration(3723) == "1 hr 2 min")
        #expect(TimeFormat.duration(2700) == "45 min")
        #expect(TimeFormat.duration(3600) == "1 hr")
        #expect(TimeFormat.sleepDelay(1800) == "30 min")
        #expect(TimeFormat.sleepDelay(40) == "40 sec")
        #expect(TimeFormat.sleepDelayLong(1800) == "30 minutes")
        #expect(TimeFormat.sleepDelayLong(60) == "1 minute")
        #expect(TimeFormat.sleepDelayLong(40) == "40 seconds")
        #expect(TimeFormat.sleepDelayLong(0.5) == "1 second")
    }
}

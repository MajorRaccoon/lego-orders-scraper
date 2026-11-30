import XCTest
@testable import LegoCore

/// Text of a made-up Points History page, in the layout of the real one (numbers changed).
func insidersPage(_ rows: [String]) -> String {
    """
    My Membership
    Points History
    Points are only applied to your point balance once the order has been shipped.
    Points Earned
    Purchases Made
    Rewards Redeemed
    Purchase Date\tPurchase\tPoints Earned
    \(rows.joined(separator: "\n"))
    1
    2
    3
    Communication Language Preference:
    English
    """
}

let insidersRowOnline = """
11/27/2026\tWEB_T100000101\t
Invoice: WEB_5550000101
+1142
SKU: 6000001
+182
Item 75444 AT-RT™ Attack
+234
Item SPECIAL BOX, NO. 43 SKU: 6000002
+0
Item MINI HEAD NO. 1965 SKU: 6000003
+0
Invoice: WEB_5550000102
+65
SKU: 6000004
+65

"""

let insidersRowStore = """
11/15/2026\tLBR_20261115_0001_1_LEGO0000000001\t
Invoice: LBR_20261115_0001_1_LEGO0000000001
+1747
SKU: 6000005
+70
SKU: 6000005
+70
Item 11385 Star Trek: U.S.S. Enterprise NCC-1701™ Bridge
+1397
Item 30715 Cute Animal Birthday Party
+0

"""

final class InsidersParsingTests: XCTestCase {
    func testParsesPurchasesInvoicesAndItems() {
        let purchases = parseInsidersPurchases(insidersPage([insidersRowOnline, insidersRowStore]))
        XCTAssertEqual(purchases.map(\.purchaseID), ["WEB_T100000101", "LBR_20261115_0001_1_LEGO0000000001"])

        let web = purchases[0]
        XCTAssertEqual(web.date, "11/27/2026")
        XCTAssertEqual(web.simpleDate, SimpleDate.valid(year: 2026, month: 11, day: 27))
        XCTAssertEqual(web.channel, "Online")
        XCTAssertEqual(web.orderNumber, "T100000101")
        XCTAssertEqual(web.invoices.map(\.number), ["WEB_5550000101", "WEB_5550000102"])
        XCTAssertEqual(web.invoices.map(\.points), [1142, 65])
        XCTAssertEqual(web.points, 1207)
        let items = web.invoices[0].items
        XCTAssertEqual(items.map(\.sku), ["6000001", nil, "6000002", "6000003"])
        XCTAssertEqual(items.map(\.itemNumber), [nil, "75444", nil, nil])
        XCTAssertEqual(items.map(\.name), [nil, "AT-RT Attack", "SPECIAL BOX, NO. 43", "MINI HEAD NO. 1965"])
        XCTAssertEqual(items.map(\.points), [182, 234, 0, 0])
        XCTAssertEqual(web.invoices[1].items.map(\.sku), ["6000004"])

        let store = purchases[1]
        XCTAssertEqual(store.channel, "LEGO Store")
        XCTAssertNil(store.orderNumber)
        XCTAssertEqual(store.points, 1747)
        XCTAssertEqual(store.items.count, 4)  // the same SKU twice stays two lines
        XCTAssertEqual(store.items[2].name, "Star Trek: U.S.S. Enterprise NCC-1701 Bridge")
        XCTAssertEqual(store.items[2].itemNumber, "11385")

        // Page numbers and other text aren't purchases; an empty page has none.
        XCTAssertTrue(parseInsidersPurchases(insidersPage([])).isEmpty)
        XCTAssertTrue(parseInsidersPurchases("").isEmpty)
    }

    func testFilesAndMerge() throws {
        let purchases = parseInsidersPurchases(insidersPage([insidersRowOnline, insidersRowStore]))
        // JSON round trip.
        guard case let .array(list) = try JSONParser.parse(insidersJSON(purchases)) else { return XCTFail("not a JSON list") }
        XCTAssertEqual(list.compactMap(InsidersPurchase.fromJSON), purchases)
        // CSV: one row per item, the header first.
        let csv = insidersCSV(purchases).components(separatedBy: "\r\n").filter { !$0.isEmpty }
        XCTAssertEqual(csv.first, insidersCSVHeader.joined(separator: ","))
        XCTAssertEqual(csv.count, 1 + 5 + 4)
        XCTAssertTrue(csv[2].hasPrefix("11/27/2026,WEB_T100000101,Online,T100000101,1207,WEB_5550000101,1142,75444,,AT-RT Attack,234"))
        // HTML: stats, a section per purchase, a link to the online order, Back to top.
        let html = renderInsidersHTML(purchases)
        XCTAssertTrue(html.contains("<div class=\"n\">2,954</div><div class=\"l\">Points earned</div>"))
        XCTAssertTrue(html.contains("id=\"p-WEB_T100000101\"") && html.contains(orderDetailURL("T100000101")))
        XCTAssertTrue(html.contains("<h1 id=\"top\">") && html.contains("href=\"#top\""))
        // Merge: this run's purchases win, saved ones are kept, newest first.
        let old = InsidersPurchase(purchaseID: "WEB_T100000001", date: "01/05/2025", invoices: [InsidersInvoice(number: "X", points: 10)])
        var changed = purchases[1]; changed.invoices = []
        let merged = mergeInsidersPurchases([purchases[0]], previous: [old, changed, purchases[0]])
        XCTAssertEqual(merged.map(\.purchaseID), ["WEB_T100000101", "LBR_20261115_0001_1_LEGO0000000001", "WEB_T100000001"])
    }
}

/// A fake Points History: pages of purchases behind page buttons.
@MainActor
final class FakeInsidersPage: PagedBrowserPage {
    var pages: [String]
    var current = 0
    var signedOut = false
    var clicked: [Int] = []
    /// Google results for each SKU: the links on the results page.
    var searchResults: [String: [String]] = [:]
    var blockedByGoogle = false
    var currentURL = ""
    init(pages: [String]) { self.pages = pages }

    var googleVisits: [String] = []
    func goto(_ url: String, timeout: Double) async throws {
        if url.contains("google.") { googleVisits.append(url) }
        currentURL = blockedByGoogle && url.contains("google.") ? "https://www.google.com/sorry/index" : url
        if !url.contains("google.") { current = 0 }
    }
    func pageHTML() async -> String { "" }
    var searchesTyped: [String] = []
    func submitSearch(_ query: String) async -> Bool {
        guard currentURL.contains("google.") else { return false }
        searchesTyped.append(query)
        var c = URLComponents(string: "https://www.google.com/search")!
        c.queryItems = [URLQueryItem(name: "q", value: query)]
        currentURL = blockedByGoogle ? "https://www.google.com/sorry/index" : c.url!.absoluteString
        return true
    }
    /// Results only DuckDuckGo has (Google shows nothing for these SKUs).
    var duckOnlyResults: [String: [String]] = [:]
    func linkHrefs() async -> [String] {
        if currentURL.contains("duckduckgo."), let q = URLComponents(string: currentURL)?.queryItems?.first(where: { $0.name == "q" })?.value {
            return duckOnlyResults.first { q.contains($0.key) }.map { $0.value.map { "https://duckduckgo.com/l/?uddg=" + ($0.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? $0) } } ?? []
        }
        guard let q = URLComponents(string: currentURL)?.queryItems?.first(where: { $0.name == "q" })?.value else { return [] }
        return searchResults.first { q.contains($0.key) }?.value ?? []
    }
    func dismissInterstitials() async {}
    func isSignedOut() async -> Bool { signedOut }
    func mainText() async throws -> String { pages[current] }
    func orderLinkCount() async -> Int { 0 }
    func isLoadMoreVisible() async -> Bool { false }
    func clickLoadMore() async throws {}
    func waitForText(_ pattern: String, timeout: Double) async throws -> Bool {
        Rx.search("(?m)" + pattern, pages[current]) != nil
    }
    func waitForLoadMore(timeout: Double) async throws -> Bool { false }
    func sleep(_ seconds: Double) async throws { try Task.checkCancellation() }
    func clickPageNumber(_ n: Int) async -> Bool {
        guard n <= pages.count else { return false }
        clicked.append(n); current = n - 1
        return true
    }
    func clickLabel(_ label: String) async -> Bool { false }
}

@MainActor
final class InsidersScraperTests: XCTestCase {
    var tmp: URL!
    override func setUp() async throws {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("insiders-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: tmp) }

    func row(_ n: Int, _ date: String) -> String {
        "\(date)\tWEB_T10000\(String(format: "%04d", n))\t\nInvoice: WEB_555\(n)\n+\(n * 10)\nSKU: 600\(n)\n+\(n * 10)\n"
    }

    func options() -> InsidersOptions {
        var o = InsidersOptions(jsonURL: tmp.appendingPathComponent(insidersJSONName),
                                csvURL: tmp.appendingPathComponent(insidersCSVName),
                                htmlURL: tmp.appendingPathComponent(insidersHTMLName))
        o.delay = 0; o.pageWait = 1
        return o
    }

    func testReadsEveryPageThenStopsAtSavedOnes() async throws {
        let pages = [insidersPage([row(5, "11/05/2026"), row(4, "10/04/2026")]),
                     insidersPage([row(3, "09/03/2026"), row(2, "08/02/2026")]),
                     insidersPage([row(1, "07/01/2026")])]
        var log: [String] = []
        let page = FakeInsidersPage(pages: pages)
        let all = try await InsidersScraper(page: page, stop: StopFlag(), log: { log.append($0) }, waitForLogin: {}).run(options())
        XCTAssertEqual(all.map(\.orderNumber), ["T100000005", "T100000004", "T100000003", "T100000002", "T100000001"])
        XCTAssertEqual(page.clicked, [2, 3])
        XCTAssertTrue(FileManager.default.fileExists(atPath: tmp.appendingPathComponent(insidersHTMLName).path))
        XCTAssertTrue(log.contains("(that was the last page)"))

        // Next run: a new purchase on page 1; page 2 has only saved ones, so it stops there.
        page.pages[0] = insidersPage([row(6, "11/20/2026"), row(5, "11/05/2026")])
        page.pages[1] = insidersPage([row(4, "10/04/2026"), row(3, "09/03/2026")])
        page.clicked = []
        let again = try await InsidersScraper(page: page, stop: StopFlag(), log: { _ in }, waitForLogin: {}).run(options())
        XCTAssertEqual(again.count, 6)
        XCTAssertEqual(again.first?.orderNumber, "T100000006")
        XCTAssertEqual(page.clicked, [2])
    }

    func testKeepsGoingPastSavedPagesWhenEarlierRunsStoppedAtALaterDate() async throws {
        let pages = [insidersPage([row(5, "11/05/2026"), row(4, "10/04/2026")]),
                     insidersPage([row(3, "09/03/2026"), row(2, "08/02/2026")]),
                     insidersPage([row(1, "07/01/2026")])]
        // First run: back to 9/1/2026 only (stops on page 2).
        var first = options()
        first.sinceDate = SimpleDate.valid(year: 2026, month: 9, day: 1)
        let page = FakeInsidersPage(pages: pages)
        _ = try await InsidersScraper(page: page, stop: StopFlag(), log: { _ in }, waitForLogin: {}).run(first)
        XCTAssertEqual(page.clicked, [2])
        // Second run, back to 2010: page 1 only has saved purchases, but older ones were never read,
        // so it keeps going to the last page.
        var second = options()
        second.sinceDate = SimpleDate.valid(year: 2010, month: 1, day: 1)
        page.clicked = []
        let all = try await InsidersScraper(page: page, stop: StopFlag(), log: { _ in }, waitForLogin: {}).run(second)
        XCTAssertEqual(all.count, 5)
        XCTAssertEqual(page.clicked, [2, 3])
        // Third run: now everything is read, so a page of saved purchases ends it.
        page.clicked = []
        _ = try await InsidersScraper(page: page, stop: StopFlag(), log: { _ in }, waitForLogin: {}).run(second)
        XCTAssertEqual(page.clicked, [])
    }

    func testSinceDateAndMaximum() async throws {
        let pages = [insidersPage([row(5, "11/05/2026"), row(4, "10/04/2026")]),
                     insidersPage([row(3, "09/03/2026"), row(2, "08/02/2026")])]
        var o = options()
        o.sinceDate = SimpleDate.valid(year: 2026, month: 9, day: 1)
        let page = FakeInsidersPage(pages: pages)
        let since = try await InsidersScraper(page: page, stop: StopFlag(), log: { _ in }, waitForLogin: {}).run(o)
        XCTAssertEqual(since.map(\.orderNumber), ["T100000005", "T100000004", "T100000003"])

        var m = options(); m.fresh = true; m.maxPurchases = 3
        let most = try await InsidersScraper(page: FakeInsidersPage(pages: pages), stop: StopFlag(), log: { _ in }, waitForLogin: {}).run(m)
        XCTAssertEqual(most.count, 3)
    }
}


/// A Brickset set page, cut down to the fields the app reads (structure as on brickset.com).
func bricksetPage(number: String, name: String, itemNumbers: String) -> String {
    """
    <html><head><title>LEGO \(number) | Brickset</title></head><body><section class="featurebox"><dl>
    <dt>Number</dt>
    <dd>\(number)</dd>
    <dt>Name</dt>
    <dd>\(name)</dd>
    <dt>Theme</dt>
    <dd><a href="/sets/theme-Promotional">Promotional</a></dd>
    <dt>Barcodes</dt>
    <dd>UPC: 673419426466<br/>EAN: 5702018071939</dd>
    <dt>LEGO item numbers</dt>
    <dd>\(itemNumbers)</dd>
    </dl></section></body></html>
    """
}

final class SKULookupTests: XCTestCase {
    func testReadsBricksetSetPages() {
        let page = bricksetPage(number: "40914-1", name: "Retro Jukebox", itemNumbers: "NA: 6590870<br/>EU: 6590869")
        let info = parseBricksetSetPage(page, sku: "6590870", url: "https://brickset.com/sets/40914-1/Retro-Jukebox")
        XCTAssertEqual(info, SKUInfo(itemNumber: "40914", name: "Retro Jukebox", url: "https://brickset.com/sets/40914-1/Retro-Jukebox"))
        XCTAssertNotNil(parseBricksetSetPage(page, sku: "6590869", url: "u"))     // the EU number too
        XCTAssertNil(parseBricksetSetPage(page, sku: "659087", url: "u"))         // not part of a longer number
        XCTAssertNil(parseBricksetSetPage(page, sku: "6000001", url: "u"))        // a page for another SKU
        // A page without a LEGO item numbers field that mentions the SKU elsewhere (e.g. in its notes).
        let noField = "<dl><dt>Number</dt><dd>40775-1</dd><dt>Name</dt><dd>Mini Knight&#39;s Castle</dd>"
            + "<dt>Notes</dt><dd>Gift with purchase, LEGO item 6000020.</dd></dl>"
        XCTAssertEqual(parseBricksetSetPage(noField, sku: "6000020", url: "u")?.itemNumber, "40775")
        XCTAssertEqual(parseBricksetSetPage(noField, sku: "6000020", url: "u")?.name, "Mini Knight's Castle")
        XCTAssertNil(parseBricksetSetPage(noField, sku: "6000021", url: "u"))
        let amp = bricksetPage(number: "75427-1", name: "Throne Room Duel &amp; A-Wing", itemNumbers: "NA: 6588632")
        XCTAssertEqual(parseBricksetSetPage(amp, sku: "6588632", url: "u")?.name, "Throne Room Duel & A-Wing")
        XCTAssertEqual(decodeHTMLEntities("Vader&#39;s &#x2019;x&rsquo; &lt;b&gt;"), "Vader's \u{2019}x&rsquo; <b>")
    }

    func testFindsBricksetLinksInSearchResults() {
        let links = bricksetSetLinks([
            "https://www.google.com/preferences",
            "https://brickset.com/sets/40914-1/Retro-Jukebox",
            "https://www.google.com/url?q=https://brickset.com/sets/40914-1/Retro-Jukebox&sa=U",
            "https://www.brickset.com/sets/75427-1/SMART-Play?x=1#top",
            "https://brickset.com/sets/theme-Promotional",
            "https://brickset.com/minifigs/sw0001",
        ])
        XCTAssertEqual(links, ["https://brickset.com/sets/40914-1/Retro-Jukebox", "https://brickset.com/sets/75427-1/SMART-Play"])
        XCTAssertEqual(resultSites(["https://www.google.com/preferences", "https://www.google.com/url?q=https://www.reddit.com/r/x&sa=U",
                                    "https://brickset.com/sets/40914-1", "https://www.reddit.com/r/y"]), ["www.reddit.com", "brickset.com"])
        // Google's other link form: an empty q first, the link in url.
        XCTAssertEqual(bricksetSetLinks(["https://www.google.com/url?esrc=s&q=&rct=j&sa=U&url=https://brickset.com/sets/40914-1/Retro-Jukebox&ved=x"]),
                       ["https://brickset.com/sets/40914-1/Retro-Jukebox"])
        XCTAssertEqual(describeSearchPage(url: "https://www.google.com/search?q=x", html: "<html><title>Before you continue</title></html>",
                                          text: "  Before you\n continue to Google  ", linkCount: 3),
                       "page www.google.com/search, title \"Before you continue\", 3 link(s), text: \"Before you continue to Google\"")
        XCTAssertEqual(googleWebSearchURL(query: "6590870 site:brickset.com"), "https://www.google.com/search?q=6590870%20site:brickset.com&udm=14&hl=en")
        XCTAssertTrue(googleSearchURL(forSKU: "6590870").hasPrefix("https://www.google.com/search?q=6590870%20site:brickset.com"))
    }

    func testCacheAndApplying() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("sku-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        // A dictionary literal keeps a key whose value is nil: "6000009" was looked up and not found.
        let cache: SKUCache = ["6590870": SKUInfo(itemNumber: "40914", name: "Retro Jukebox", url: "https://brickset.com/sets/40914-1"),
                               "6000009": nil]
        try saveSKUCache(cache, to: url)
        XCTAssertEqual(loadSKUCache(url).count, 2)
        XCTAssertEqual(loadSKUCache(url)["6590870"] ?? nil, cache["6590870"] ?? nil)
        XCTAssertTrue(loadSKUCache(url).keys.contains("6000009") && (loadSKUCache(url)["6000009"] ?? nil) == nil)
        // "Not found" from an older lookup version (no __version) is tried again; found answers stay.
        try #"{"6590870": {"item_number": "40914", "name": "Retro Jukebox", "url": "u"}, "6000009": null}"#
            .write(to: url, atomically: true, encoding: .utf8)
        XCTAssertEqual(Array(loadSKUCache(url).keys), ["6590870"])

        let p = InsidersPurchase(purchaseID: "WEB_T100000301", date: "11/21/2026", invoices: [InsidersInvoice(number: "I", points: 0, items: [
            InsidersItem(itemNumber: nil, sku: "6590870", name: nil, points: 0),
            InsidersItem(itemNumber: nil, sku: "6000009", name: nil, points: 0),
            InsidersItem(itemNumber: nil, sku: "6000010", name: "BRICK 1X3", points: 0),   // a part: not looked up
            InsidersItem(itemNumber: nil, sku: "6000011", name: nil, points: 0),
        ])])
        XCTAssertEqual(skusToLookUp([p], cache, retryNotFound: false), ["6000011"])
        XCTAssertEqual(skusToLookUp([p], cache, retryNotFound: true), ["6000009", "6000011"])
        let applied = applySKUInfo([p], cache)[0].items
        XCTAssertEqual(applied.map(\.itemNumber), ["40914", nil, nil, nil])
        XCTAssertEqual(applied.map(\.name), ["Retro Jukebox", nil, "BRICK 1X3", nil])
        XCTAssertEqual(applied[0].bricksetURL, "https://brickset.com/sets/40914-1")
    }
}

@MainActor
final class SKULookupScraperTests: XCTestCase {
    func testSKULookupFileCanBeIgnored() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("skufile-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let row = """
        11/21/2026\tWEB_T100000302\t
        Invoice: WEB_5550000302
        +100
        SKU: 6590870
        +0
        SKU: 6000021
        +0

        """
        var o = InsidersOptions(jsonURL: tmp.appendingPathComponent(insidersJSONName), csvURL: tmp.appendingPathComponent(insidersCSVName),
                                htmlURL: nil)
        o.delay = 0; o.pageWait = 1; o.lookupDelay = 0
        o.skuCacheURL = tmp.appendingPathComponent(skuLookupName)
        // The file knows 6590870 (e.g. from a receipt) and 6000021; nothing can be found online.
        try saveSKUCache(["6590870": SKUInfo(itemNumber: "40914", name: "Retro Jukebox", url: ""),
                          "6000021": SKUInfo(itemNumber: "40001", name: "Test Set", url: "")], to: o.skuCacheURL!)
        let page = FakeInsidersPage(pages: [insidersPage([row])])
        let fetch: (URL) async throws -> String = { _ in "" }

        // Lookups off, file on: the file's answers are used without searching.
        var all = try await InsidersScraper(page: page, stop: StopFlag(), log: { _ in }, waitForLogin: {}, fetchHTML: fetch).run(o)
        XCTAssertEqual(all[0].items.map(\.itemNumber), ["40914", "40001"])
        XCTAssertTrue(page.googleVisits.isEmpty)

        // File off: both SKUs are looked up (and not found), the file's answers aren't used...
        o.lookUpSKUs = true; o.useSKULookupFile = false; o.fresh = true
        all = try await InsidersScraper(page: page, stop: StopFlag(), log: { _ in }, waitForLogin: {}, fetchHTML: fetch).run(o)
        XCTAssertEqual(all[0].items.map(\.itemNumber), [nil, nil])
        XCTAssertEqual(page.googleVisits.filter { $0.contains("udm=14") }.count, 2)
        // ...but stay in the file: "not found" never replaces a set it has.
        let saved = loadSKUCache(o.skuCacheURL!)
        XCTAssertEqual(saved["6590870"] ?? nil, SKUInfo(itemNumber: "40914", name: "Retro Jukebox", url: ""))
        XCTAssertEqual(saved["6000021"] ?? nil, SKUInfo(itemNumber: "40001", name: "Test Set", url: ""))
    }

    func testLooksUpEachSKUOnceAndStopsWhenGoogleBlocks() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("skus-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let row = """
        11/21/2026\tWEB_T100000301\t
        Invoice: WEB_5550000301
        +5720
        SKU: 6590870
        +0
        SKU: 6000009
        +0
        SKU: 6000012
        +0
        Item 75427 SMART Play: Throne Room Duel & A-Wing
        +4160

        """
        let page = FakeInsidersPage(pages: [insidersPage([row])])
        page.searchResults = ["6590870": ["https://www.google.com/url?q=https://brickset.com/sets/40914-1/Retro-Jukebox&sa=U"],
                              "6000009": ["https://brickset.com/sets/99999-1/Other-Set"]]
        page.duckOnlyResults = ["6000012": ["https://brickset.com/sets/40775-1/Mini-Knights-Castle"]]
        var fetched: [String] = []
        let fetch: (URL) async throws -> String = { url in
            fetched.append(url.absoluteString)
            if url.absoluteString.contains("40775") {
                return "<dl><dt>Number</dt><dd>40775-1</dd><dt>Name</dt><dd>Mini Knight&#39;s Castle</dd><dt>Notes</dt><dd>Item 6000012</dd></dl>"
            }
            return url.absoluteString.contains("40914")
                ? bricksetPage(number: "40914-1", name: "Retro Jukebox", itemNumbers: "NA: 6590870<br/>EU: 6590869")
                : bricksetPage(number: "99999-1", name: "Other Set", itemNumbers: "NA: 6111111")
        }
        var o = InsidersOptions(jsonURL: tmp.appendingPathComponent(insidersJSONName), csvURL: tmp.appendingPathComponent(insidersCSVName),
                                htmlURL: tmp.appendingPathComponent(insidersHTMLName))
        o.delay = 0; o.pageWait = 1; o.lookupDelay = 0
        o.lookUpSKUs = true; o.skuCacheURL = tmp.appendingPathComponent(skuLookupName)
        let all = try await InsidersScraper(page: page, stop: StopFlag(), log: { _ in }, waitForLogin: {}, fetchHTML: fetch).run(o)
        let items = all[0].items
        XCTAssertEqual(items.map(\.itemNumber), ["40914", nil, "40775", "75427"])  // 6000012 only through DuckDuckGo
        XCTAssertEqual(items.map(\.name), ["Retro Jukebox", nil, "Mini Knight's Castle", "SMART Play: Throne Room Duel & A-Wing"])
        XCTAssertEqual(fetched, ["https://brickset.com/sets/40914-1/Retro-Jukebox", "https://brickset.com/sets/99999-1/Other-Set",
                                 "https://brickset.com/sets/40775-1/Mini-Knights-Castle"])
        // DuckDuckGo first (6000012 is found there); then Google's Web tab (6590870 is found there);
        // typed into Google with "-ai" only for the SKU still missing.
        XCTAssertEqual(page.googleVisits.filter { $0.contains("udm=14") }.count, 2)
        XCTAssertEqual(page.searchesTyped, ["6000009 site:brickset.com -ai"])
        let csv = try String(contentsOf: o.csvURL, encoding: .utf8)
        XCTAssertTrue(csv.contains(",40914,6590870,Retro Jukebox,0,https://brickset.com/sets/40914-1/Retro-Jukebox"))

        // Next run: both SKUs were asked already, so no searches; with Google blocking, it stops cleanly.
        fetched = []
        _ = try await InsidersScraper(page: page, stop: StopFlag(), log: { _ in }, waitForLogin: {}, fetchHTML: fetch).run(o)
        XCTAssertTrue(fetched.isEmpty)
        var log: [String] = []
        page.blockedByGoogle = true
        o.fresh = true  // retries the SKU that wasn't found
        _ = try await InsidersScraper(page: page, stop: StopFlag(), log: { log.append($0) }, waitForLogin: {}, fetchHTML: fetch).run(o)
        XCTAssertTrue(log.contains { $0.contains("Google Web (6000009 site:brickset.com): asked for its robot check") })
        XCTAssertFalse(log.contains { $0.contains("-ai)") })  // not asked again once Google showed its robot check
        XCTAssertTrue(fetched.isEmpty)
    }
}

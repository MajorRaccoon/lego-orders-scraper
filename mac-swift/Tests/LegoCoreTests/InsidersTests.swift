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
    init(pages: [String]) { self.pages = pages }

    func goto(_ url: String, timeout: Double) async throws { current = 0 }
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

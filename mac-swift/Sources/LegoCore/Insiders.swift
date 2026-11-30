import Foundation

// LEGO Insiders "Points History": every purchase that earned points, online (WEB_T...) and in
// LEGO Stores (LBR_...), with its invoices and the points each item earned. The page shows
// points, not prices. Ten purchases per page, with page buttons (1 2 3 ... 24) at the bottom.
//
// Page text (one value per line):
//     Purchase Date    Purchase    Points Earned
//     11/27/2026    WEB_T100000001
//     Invoice: WEB_5550000001
//     +1142
//     SKU: 6000001
//     +182
//     Item 75444 AT-RT Attack
//     +234
//     Item SPECIAL BOX, NO. 43 SKU: 6535979
//     +0

public let insidersPurchasesURL = "https://www.lego.com/en-us/insiders/account#purchased"
/// The apps' default "on or after" date in Insiders points mode: early enough to read every purchase.
public let insidersDefaultSinceDate = SimpleDate(year: 2010, month: 1, day: 1)
public let insidersJSONName = "lego_insiders_purchases.json"
public let insidersCSVName = "lego_insiders_purchases.csv"
public let insidersHTMLName = "lego_insiders_purchases.html"
/// How far back earlier runs have read the Points History ("all" = to the last page, or a date).
public let insidersProgressName = "lego_insiders_progress.json"

/// One line under an invoice: a set ("Item 75444 AT-RT Attack"), a part or bag ("Item BRICK 1X3
/// SKU: 362201"), or just LEGO's article number ("SKU: 6000001"), with the points it earned.
public struct InsidersItem: Equatable {
    public var itemNumber: String?
    public var sku: String?
    public var name: String?
    public var points: Int
    /// For a line that had only a SKU: the Brickset page its set number and name came from.
    public var bricksetURL: String?

    public init(itemNumber: String?, sku: String?, name: String?, points: Int, bricksetURL: String? = nil) {
        self.itemNumber = itemNumber; self.sku = sku; self.name = name; self.points = points; self.bricksetURL = bricksetURL
    }

    func toJSON() -> JSONValue {
        .object([("item_number", str(itemNumber)), ("sku", str(sku)), ("name", str(name)), ("points", .int(points)),
                 ("brickset_url", str(bricksetURL))])
    }

    static func fromJSON(_ d: JSONValue) -> InsidersItem {
        InsidersItem(itemNumber: d["item_number"]?.stringValue, sku: d["sku"]?.stringValue,
                     name: d["name"]?.stringValue, points: d["points"]?.intValue ?? 0,
                     bricksetURL: d["brickset_url"]?.stringValue)
    }
}

public struct InsidersInvoice: Equatable {
    public var number: String
    public var points: Int
    public var items: [InsidersItem]

    public init(number: String, points: Int, items: [InsidersItem] = []) {
        self.number = number; self.points = points; self.items = items
    }

    func toJSON() -> JSONValue {
        .object([("invoice", .string(number)), ("points", .int(points)), ("items", .array(items.map { $0.toJSON() }))])
    }

    static func fromJSON(_ d: JSONValue) -> InsidersInvoice {
        var items: [InsidersItem] = []
        if case let .array(list)? = d["items"] { items = list.map(InsidersItem.fromJSON) }
        return InsidersInvoice(number: d["invoice"]?.stringValue ?? "", points: d["points"]?.intValue ?? 0, items: items)
    }
}

public struct InsidersPurchase: Equatable {
    /// As shown: "WEB_T100000101" (an online order) or "LBR_20261115_0001_1_LEGO0000000001" (a LEGO Store).
    public var purchaseID: String
    /// As shown: "11/27/2026".
    public var date: String
    public var invoices: [InsidersInvoice]

    public init(purchaseID: String, date: String, invoices: [InsidersInvoice] = []) {
        self.purchaseID = purchaseID; self.date = date; self.invoices = invoices
    }

    /// The LEGO.com order number of an online purchase ("T100000101"), else nil.
    public var orderNumber: String? { Rx.search("(T\\d{6,12})", purchaseID)?[1] ?? nil }

    public var channel: String {
        if purchaseID.hasPrefix("WEB_") { return "Online" }
        if purchaseID.hasPrefix("LBR_") { return "LEGO Store" }
        return "Other"
    }

    /// Points for the whole purchase (all its invoices).
    public var points: Int { invoices.reduce(0) { $0 + $1.points } }

    public var items: [InsidersItem] { invoices.flatMap(\.items) }

    public var simpleDate: SimpleDate? {
        guard let g = Rx.match("^(\\d{1,2})/(\\d{1,2})/(\\d{4})$", date), let m = g[1].flatMap({ Int($0) }),
              let d = g[2].flatMap({ Int($0) }), let y = g[3].flatMap({ Int($0) }) else { return nil }
        return SimpleDate.valid(year: y, month: m, day: d)
    }

    public func toJSON() -> JSONValue {
        .object([
            ("purchase_id", .string(purchaseID)),
            ("date", .string(date)),
            ("channel", .string(channel)),
            ("order_number", str(orderNumber)),
            ("points", .int(points)),
            ("invoices", .array(invoices.map { $0.toJSON() })),
        ])
    }

    public static func fromJSON(_ d: JSONValue) -> InsidersPurchase? {
        guard let id = d["purchase_id"]?.stringValue else { return nil }
        var invoices: [InsidersInvoice] = []
        if case let .array(list)? = d["invoices"] { invoices = list.map(InsidersInvoice.fromJSON) }
        return InsidersPurchase(purchaseID: id, date: d["date"]?.stringValue ?? "", invoices: invoices)
    }
}

private func str(_ s: String?) -> JSONValue { s.map(JSONValue.string) ?? .null }

// MARK: - Reading the page

/// Every purchase on one Points History page, in page order (newest first).
public func parseInsidersPurchases(_ text: String) -> [InsidersPurchase] {
    var purchases: [InsidersPurchase] = []
    enum Pending { case invoice(String), item(InsidersItem) }
    var pending: Pending?

    for line in nonEmptyStrippedLines(text) {
        if line.hasPrefix("Communication Language Preference") { break }
        if let g = Rx.match("^(\\d{1,2}/\\d{1,2}/\\d{4})\\s+([A-Z]{2,6}_\\S+)$", line), let date = g[1], let id = g[2] {
            purchases.append(InsidersPurchase(purchaseID: id, date: date))
            pending = nil
            continue
        }
        guard !purchases.isEmpty else { continue }
        if let g = Rx.match("^Invoice:\\s*(\\S+)$", line), let number = g[1] {
            pending = .invoice(number)
        } else if let g = Rx.match("^SKU:\\s*(\\S+)$", line), let sku = g[1] {
            pending = .item(InsidersItem(itemNumber: nil, sku: sku, name: nil, points: 0))
        } else if let g = Rx.match("^Item\\s+(.+)$", line), let rest = g[1] {
            pending = .item(insidersItem(rest))
        } else if let g = Rx.match("^([+\\-\u{2212}])\\s*([\\d,]+)$", line), let sign = g[1], let digits = g[2],
                  let value = Int(digits.replacingOccurrences(of: ",", with: "")) {
            let points = sign == "+" ? value : -value
            switch pending {
            case let .invoice(number)?:
                purchases[purchases.count - 1].invoices.append(InsidersInvoice(number: number, points: points))
            case var .item(item)?:
                item.points = points
                if purchases[purchases.count - 1].invoices.isEmpty {
                    purchases[purchases.count - 1].invoices.append(InsidersInvoice(number: "", points: 0))
                }
                let last = purchases[purchases.count - 1].invoices.count - 1
                purchases[purchases.count - 1].invoices[last].items.append(item)
            case nil:
                break
            }
            pending = nil
        }
    }
    return purchases
}

/// "75444 AT-RT Attack" -> number + name; "SPECIAL BOX, NO. 43 SKU: 6535979" -> name + SKU.
func insidersItem(_ rest: String) -> InsidersItem {
    let clean = { (s: String) -> String in
        let ascii = cleanItemName(s)
        let ns = ascii as NSString
        return Rx.compile("\\s+").stringByReplacingMatches(in: ascii, range: NSRange(location: 0, length: ns.length), withTemplate: " ")
            .trimmingCharacters(in: .whitespaces)
    }
    if let g = Rx.match("^(.*?)\\s*SKU:\\s*(\\S+)$", rest), let name = g[1], let sku = g[2] {
        return InsidersItem(itemNumber: nil, sku: sku, name: name.isEmpty ? nil : clean(name), points: 0)
    }
    if let g = Rx.match("^(\\d{3,8})\\s+(.+)$", rest), let number = g[1], let name = g[2] {
        return InsidersItem(itemNumber: number, sku: nil, name: clean(name), points: 0)
    }
    return InsidersItem(itemNumber: nil, sku: nil, name: clean(rest), points: 0)
}

// MARK: - Files

/// Purchases from this run first, then saved ones not seen this time; newest first by date.
public func mergeInsidersPurchases(_ fresh: [InsidersPurchase], previous: [InsidersPurchase]) -> [InsidersPurchase] {
    var all = fresh
    let seen = Set(fresh.map(\.purchaseID))
    all += previous.filter { !seen.contains($0.purchaseID) }
    return all.enumerated().sorted { a, b in
        switch (a.element.simpleDate, b.element.simpleDate) {
        case let (x?, y?) where x != y: return x > y
        case (.some, .none): return true
        case (.none, .some): return false
        default: return a.offset < b.offset
        }
    }.map(\.element)
}

public func loadInsidersPurchases(_ url: URL) -> [InsidersPurchase] {
    guard let text = try? String(contentsOf: url, encoding: .utf8), let value = try? JSONParser.parse(text),
          case let .array(list) = value else { return [] }
    return list.compactMap(InsidersPurchase.fromJSON)
}

public func insidersJSON(_ purchases: [InsidersPurchase]) -> String {
    JSONWriter.write(.array(purchases.map { $0.toJSON() }))
}

public let insidersCSVHeader = ["purchase_date", "purchase_id", "channel", "order_number", "purchase_points",
                                "invoice", "invoice_points", "item_number", "sku", "item_name", "item_points", "brickset_url"]

/// One row per item (a purchase with no item lines gets one row with the item columns blank).
public func insidersCSV(_ purchases: [InsidersPurchase]) -> String {
    var rows = [insidersCSVHeader.map(csvField).joined(separator: ",")]
    for p in purchases {
        let head = [p.date, p.purchaseID, p.channel, p.orderNumber ?? "", String(p.points)]
        var wrote = false
        for inv in p.invoices {
            for it in inv.items {
                rows.append((head + [inv.number, String(inv.points), it.itemNumber ?? "", it.sku ?? "", it.name ?? "",
                                     String(it.points), it.bricksetURL ?? ""]).map(csvField).joined(separator: ","))
                wrote = true
            }
        }
        if !wrote { rows.append((head + ["", "", "", "", "", "", ""]).map(csvField).joined(separator: ",")) }
    }
    return rows.joined(separator: "\r\n") + "\r\n"
}

/// Writes the JSON, CSV and (optionally) HTML files, each atomically.
public func writeInsidersOutputs(_ purchases: [InsidersPurchase], json: URL, csv: URL, html: URL?) throws {
    try atomicWrite(json, text: insidersJSON(purchases))
    try atomicWrite(csv, text: insidersCSV(purchases))
    if let html { try atomicWrite(html, text: renderInsidersHTML(purchases)) }
}

// MARK: - HTML report

public func renderInsidersHTML(_ purchases: [InsidersPurchase], now: Date = Date()) -> String {
    let title = "LEGO Insiders Purchases"
    let totalPoints = purchases.reduce(0) { $0 + $1.points }
    let online = purchases.filter { $0.channel == "Online" }.count
    let store = purchases.filter { $0.channel == "LEGO Store" }.count
    let stats = [(pyCommaInt(purchases.count), "Purchases"), (pyCommaInt(totalPoints), "Points earned"),
                 (pyCommaInt(online), "Online"), (pyCommaInt(store), "LEGO Store")]
        .map { "<div class=\"stat\"><div class=\"n\">\(esc($0.0))</div><div class=\"l\">\(esc($0.1))</div></div>" }.joined()

    // Points by year, newest first.
    var byYear: [Int: (count: Int, points: Int)] = [:]
    for p in purchases { if let y = p.simpleDate?.year { byYear[y, default: (0, 0)].count += 1; byYear[y]!.points += p.points } }
    let yearRows = byYear.keys.sorted(by: >).map { y in
        "<tr><td>\(y)</td><td class=\"num\">\(byYear[y]!.count)</td><td class=\"num\">\(pyCommaInt(byYear[y]!.points))</td></tr>"
    }.joined()
    let yearTable = byYear.isEmpty ? "" : "<h2 class=\"section-title\">Points by year</h2>\n"
        + "<div class=\"monthly-wrap\"><table class=\"monthly-table\"><thead><tr><th>Year</th><th>Purchases</th><th>Points</th></tr></thead>"
        + "<tbody>\(yearRows)</tbody></table></div>\n"

    let index = purchases.map { p in
        "<tr><td><a href=\"#p-\(esc(p.purchaseID))\">\(esc(p.date))</a></td><td>\(esc(p.orderNumber ?? p.purchaseID))</td>"
            + "<td>\(esc(p.channel))</td><td class=\"num\">\(pyCommaInt(p.points))</td><td class=\"num\">\(p.items.count)</td></tr>"
    }.joined()

    let sections = purchases.map { p -> String in
        let link = p.orderNumber.map { "<p class=\"order-link\"><a href=\"\(esc(orderDetailURL($0)))\" target=\"_blank\" rel=\"noopener\">View order on LEGO.com &rarr;</a></p>" } ?? ""
        let invoices = p.invoices.map { inv -> String in
            let rows = inv.items.map { it -> String in
                let name = it.bricksetURL.map { "<a href=\"\(esc($0))\" target=\"_blank\" rel=\"noopener\">\(esc(it.name ?? "—"))</a>" } ?? esc(it.name ?? "—")
                return "<tr><td class=\"item-name\">\(name)</td><td class=\"item-number\">\(esc(it.itemNumber ?? "—"))</td>"
                    + "<td class=\"item-number\">\(esc(it.sku ?? "—"))</td><td class=\"num\">\(pyCommaInt(it.points))</td></tr>"
            }.joined()
            let table = inv.items.isEmpty ? "" : "<table class=\"items-table\"><thead><tr><th>Item</th><th>Item #</th><th>SKU</th><th>Points</th></tr></thead><tbody>\(rows)</tbody></table>"
            return "<p class=\"no-detail\">Invoice \(esc(inv.number.isEmpty ? "—" : inv.number)): \(pyCommaInt(inv.points)) points</p>" + table
        }.joined()
        return "<section class=\"order\" id=\"p-\(esc(p.purchaseID))\"><div class=\"order-head\">"
            + "<h2>\(esc(p.orderNumber ?? p.purchaseID))</h2><span class=\"badge\">\(esc(p.channel))</span>"
            + "<span class=\"date\">\(esc(p.date))</span><span class=\"total\">\(pyCommaInt(p.points)) points</span></div>"
            + link + invoices
            + "<p class=\"back-to-top\"><a href=\"#top\">&uarr; Back to top</a></p></section>"
    }.joined(separator: "\n")

    return "<!doctype html>\n<html lang=\"en\">\n<head>\n<meta charset=\"utf-8\">\n"
        + "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">\n"
        + "<title>\(esc(title))</title>\n" + htmlStyle + "</head>\n<body>\n<div class=\"wrap\">\n"
        + "<h1 id=\"top\">\(esc(title))</h1>\n<p class=\"generated\">Generated \(esc(generatedTimestamp(now)))</p>\n"
        + "<div class=\"stats\">\(stats)</div>\n"
        + "<p class=\"monthly-note\">From the LEGO Insiders Points History page. It shows points, not prices; points are added once an order ships.</p>\n"
        + yearTable
        + (purchases.isEmpty ? "<p class=\"no-detail\">No purchases found.</p>\n"
           : "<table class=\"index-table\"><thead><tr><th>Date</th><th>Purchase</th><th>Where</th><th>Points</th><th>Items</th></tr></thead>"
             + "<tbody>\(index)</tbody></table>\n" + sections + "\n")
        + "</div>\n</body>\n</html>\n"
}

// MARK: - How far back earlier runs read

/// How far back the saved purchases are complete: every page (`.all`), or back to a date.
public enum InsidersCoverage: Equatable {
    case all
    case backTo(SimpleDate)

    /// Does this cover a run that wants purchases back to `since` (nil = every purchase)?
    func covers(_ since: SimpleDate?) -> Bool {
        switch self {
        case .all: return true
        case let .backTo(date): return since.map { date <= $0 } ?? false
        }
    }

    /// The wider of the two.
    func union(_ other: InsidersCoverage?) -> InsidersCoverage {
        switch (self, other) {
        case (.all, _), (_, .all?): return .all
        case let (.backTo(a), .backTo(b)?): return .backTo(min(a, b))
        default: return self
        }
    }
}

func loadInsidersCoverage(_ url: URL) -> InsidersCoverage? {
    guard let text = try? String(contentsOf: url, encoding: .utf8), let value = try? JSONParser.parse(text),
          let back = value["read_back_to"]?.stringValue else { return nil }
    if back == "all" { return .all }
    guard let g = Rx.match("^(\\d{4})-(\\d{2})-(\\d{2})$", back), let y = g[1].flatMap({ Int($0) }),
          let m = g[2].flatMap({ Int($0) }), let d = g[3].flatMap({ Int($0) }), let date = SimpleDate.valid(year: y, month: m, day: d)
    else { return nil }
    return .backTo(date)
}

func saveInsidersCoverage(_ coverage: InsidersCoverage, to url: URL) throws {
    let value: String
    switch coverage {
    case .all: value = "all"
    case let .backTo(d): value = String(format: "%04d-%02d-%02d", d.year, d.month, d.day)
    }
    try atomicWrite(url, text: JSONWriter.write(.object([("read_back_to", .string(value))])))
}

// MARK: - Fetching every page

/// A browser page that can also click page buttons and tabs (the Points History pages), and list
/// a page's links (search results).
public protocol PagedBrowserPage: BrowserPage {
    var currentURL: String { get }
    /// The address of every link on the page, in page order.
    func linkHrefs() async -> [String]
    /// The page's HTML (a Brickset set page opened in the browser).
    func pageHTML() async -> String
    /// Types `query` into the page's search box (Google's) and submits it, like a person would.
    /// False if the page has no search box.
    func submitSearch(_ query: String) async -> Bool
    /// Click the button for page `n` at the bottom of the list (or a "next page" button). False if there's none.
    func clickPageNumber(_ n: Int) async -> Bool
    /// Click a visible tab, button or link whose text is `label`. False if there's none.
    func clickLabel(_ label: String) async -> Bool
}

public struct InsidersOptions {
    public var jsonURL: URL
    public var csvURL: URL
    public var htmlURL: URL?
    /// Stop at purchases made before this date.
    public var sinceDate: SimpleDate?
    /// Stop after this many purchases.
    public var maxPurchases: Int?
    /// Read every page, even past purchases saved by an earlier run.
    public var fresh = false
    /// Seconds to wait between pages.
    public var delay: Double = 1.0
    /// Seconds to wait for a new page to show up after clicking its button.
    public var pageWait: Double = 15
    /// Look up SKU-only lines on Brickset (through a Google search); answers are kept in skuCacheURL.
    public var lookUpSKUs = false
    public var skuCacheURL: URL?
    /// Use the answers already in skuCacheURL (lego_sku_lookup.json, also filled from receipts by the
    /// Mail app). Off: every SKU is looked up again and the file's answers aren't used; answers found
    /// are still saved to it (without replacing a set it has with "not found").
    public var useSKULookupFile = true
    /// Seconds to wait between Google searches (searching too fast gets a "not a robot" check).
    public var lookupDelay: Double = 2.0

    public init(jsonURL: URL, csvURL: URL, htmlURL: URL?) {
        self.jsonURL = jsonURL; self.csvURL = csvURL; self.htmlURL = htmlURL
    }
}

/// Reads the Points History pages, newest first, saving after every page.
@MainActor
public final class InsidersScraper {
    let page: PagedBrowserPage
    let stop: StopFlag
    let log: (String) -> Void
    let waitForLogin: () async throws -> Void
    let fetchHTML: ((URL) async throws -> String)?

    /// - fetchHTML: gets a Brickset set page's HTML. By default the page is opened in the browser,
    ///   like a person would (tests pass a fake).
    public init(page: PagedBrowserPage, stop: StopFlag, log: @escaping (String) -> Void,
                waitForLogin: @escaping () async throws -> Void,
                fetchHTML: ((URL) async throws -> String)? = nil) {
        self.page = page; self.stop = stop; self.log = log; self.waitForLogin = waitForLogin; self.fetchHTML = fetchHTML
    }

    @discardableResult
    public func run(_ o: InsidersOptions) async throws -> [InsidersPurchase] {
        let previous = o.fresh ? [] : loadInsidersPurchases(o.jsonURL)
        let saved = Set(previous.map(\.purchaseID))
        // Pages of only saved purchases end the run only when earlier runs read at least as far back
        // as this one wants (e.g. not after a run that stopped at a later since date).
        let progressURL = o.jsonURL.deletingLastPathComponent().appendingPathComponent(insidersProgressName)
        let earlier = o.fresh ? nil : loadInsidersCoverage(progressURL)
        let canStopAtSaved = earlier?.covers(o.sinceDate) ?? false
        var reachedEnd: InsidersCoverage?
        if !previous.isEmpty { log("\(previous.count) purchase(s) saved by an earlier run.") }

        log("\nOpening LEGO Insiders Points History...")
        try await page.goto(insidersPurchasesURL, timeout: 30)
        await page.dismissInterstitials()
        if await page.isSignedOut() {
            log("You don't look signed in yet.\n"
                + "  1) Log in to your LEGO account in the browser panel.\n"
                + "  2) Once you're signed in, tap or click \"I've logged in, continue\".\n")
            try await waitForLogin()
            try await page.goto(insidersPurchasesURL, timeout: 30)
            await page.dismissInterstitials()
        }
        let header = "^Purchase Date"
        if try await !page.waitForText(header, timeout: 20) {
            log("  (the purchases list isn't showing -- clicking \"Purchases Made\")")
            _ = await page.clickLabel("Purchases Made")
            if try await !page.waitForText(header, timeout: 20) {
                throw ScraperError("The Points History page didn't show a list of purchases. Check that you're signed in and that it opens in the browser panel.")
            }
        }

        var found: [InsidersPurchase] = []
        var ids = Set<String>()
        var pageNumber = 1
        func save() throws {
            try writeInsidersOutputs(mergeInsidersPurchases(found, previous: previous),
                                     json: o.jsonURL, csv: o.csvURL, html: o.htmlURL)
        }

        while true {
            let onPage = parseInsidersPurchases(try await page.mainText())
            var reachedSince = false, reachedMax = false
            for p in onPage where !ids.contains(p.purchaseID) {
                if let since = o.sinceDate, let d = p.simpleDate, d < since { reachedSince = true; continue }
                if let max = o.maxPurchases, found.count >= max { reachedMax = true; break }
                ids.insert(p.purchaseID)
                found.append(p)
                log("  [\(found.count)] \(p.date)  \(p.orderNumber ?? p.purchaseID)  \(p.channel)  \(pyCommaInt(p.points)) points")
            }
            log("Page \(pageNumber): \(onPage.count) purchase(s).")
            try save()

            if stop.requested { log("Stopped."); break }
            if onPage.isEmpty { log("(no purchases on this page -- done)"); break }
            if reachedSince {
                if let since = o.sinceDate { reachedEnd = .backTo(since) }
                log("(reached purchases before the since date -- done)"); break
            }
            if reachedMax || (o.maxPurchases.map { found.count >= $0 } ?? false) { log("(reached the maximum number of purchases -- done)"); break }
            if canStopAtSaved, !saved.isEmpty, onPage.allSatisfy({ saved.contains($0.purchaseID) }) {
                log("(this page only has purchases saved by an earlier run -- done; turn on \"Refetch everything\" to read every page)")
                break
            }

            let firstID = onPage.first?.purchaseID
            guard await page.clickPageNumber(pageNumber + 1) else { reachedEnd = .all; log("(that was the last page)"); break }
            var changed = false
            var waited = 0.0
            while waited < o.pageWait {
                try await page.sleep(0.5)
                waited += 0.5
                let first = parseInsidersPurchases(try await page.mainText()).first?.purchaseID
                if first != nil && first != firstID { changed = true; break }
            }
            guard changed else { log("(page \(pageNumber + 1) didn't load within \(Int(o.pageWait))s -- stopping here)"); break }
            pageNumber += 1
            try await page.sleep(o.delay)
        }

        if let reachedEnd { try? saveInsidersCoverage(reachedEnd.union(earlier), to: progressURL) }
        var all = mergeInsidersPurchases(found, previous: previous)
        if o.lookUpSKUs, let cacheURL = o.skuCacheURL, !stop.requested {
            all = try await lookUpSKUs(all, cacheURL: cacheURL, retryNotFound: o.fresh, delay: o.lookupDelay,
                                       useFile: o.useSKULookupFile)
        } else if o.useSKULookupFile, let cacheURL = o.skuCacheURL {
            all = applySKUInfo(all, loadSKUCache(cacheURL))  // no searching: only what the file already knows
        }
        try writeInsidersOutputs(all, json: o.jsonURL, csv: o.csvURL, html: o.htmlURL)
        log("\nSaved \(all.count) purchase(s) (\(found.count) read this time), \(pyCommaInt(all.reduce(0) { $0 + $1.points })) points in all.")
        return all
    }

    /// For each SKU-only line not looked up before, search for "<SKU> site:brickset.com", open the
    /// Brickset set pages found (up to 8 per search) and keep the one that mentions the SKU. Searches,
    /// in order: DuckDuckGo with the SKU in quotes (exact matches), DuckDuckGo without quotes, then
    /// Google (typed into its search box). Saves the answers after each SKU.
    /// With `useFile` off, the answers already in the file aren't used (every SKU is looked up), but
    /// what's found is still added to it.
    func lookUpSKUs(_ purchases: [InsidersPurchase], cacheURL: URL, retryNotFound: Bool, delay: Double,
                    useFile: Bool = true) async throws -> [InsidersPurchase] {
        var fileCache = loadSKUCache(cacheURL)
        var cache = useFile ? fileCache : [:]
        if !useFile { log("\nNot using \(skuLookupName) (\"Use LEGO SKU lookup file\" is off): every SKU is looked up.") }
        let skus = skusToLookUp(purchases, cache, retryNotFound: retryNotFound)
        if skus.isEmpty { return applySKUInfo(purchases, cache) }
        log("\nLooking up \(skus.count) SKU(s) on Brickset (through DuckDuckGo, then Google)...")
        for (n, sku) in skus.enumerated() {
            if stop.requested { log("Stopped -- the other SKUs will be looked up next time."); break }
            var info: SKUInfo?
            var source = ""
            var notes: [String] = []
            var checked = Set<String>()
            var blockedBy = Set<String>()
            // DuckDuckGo with the SKU in quotes, then without; then Google's "Web" results (plain links,
            // no AI answer), then the search typed into Google with "-ai" (no AI answer either).
            let searches: [(engine: String, query: String)] = [
                ("DuckDuckGo", "\"\(sku)\" site:brickset.com"),
                ("DuckDuckGo", googleQuery(forSKU: sku)),
                ("Google Web", googleQuery(forSKU: sku)),
                ("Google", googleQuery(forSKU: sku) + " -ai"),
            ]
            for search in searches where info == nil {
                let google = search.engine.hasPrefix("Google")
                if google && blockedBy.contains("Google") { continue }  // its robot check would only come back
                let found: (links: [String], note: String, robotCheck: Bool)
                switch search.engine {
                case "Google Web": found = try await googleLinks(search.query, webTab: true)
                case "Google": found = try await googleLinks(search.query, webTab: false)
                default: found = try await duckDuckGoLinks(search.query)
                }
                if found.robotCheck { blockedBy.insert(google ? "Google" : "DuckDuckGo") }
                let fresh = found.links.filter { !checked.contains($0) }.prefix(8)
                if fresh.isEmpty {
                    notes.append("\(search.engine) (\(search.query)): \(found.links.isEmpty ? found.note : "only pages checked already")")
                    continue
                }
                var rejected = 0
                for link in fresh {
                    checked.insert(link)
                    guard let url = URL(string: link) else { continue }
                    var html = ""
                    if let fetchHTML {
                        html = (try? await fetchHTML(url)) ?? ""
                    } else if (try? await page.goto(link, timeout: 30)) != nil {
                        html = await page.pageHTML()
                    }
                    if let hit = parseBricksetSetPage(html, sku: sku, url: link) { info = hit; source = search.engine; break }
                    rejected += 1
                }
                if info == nil { notes.append("\(search.engine) (\(search.query)): \(rejected) Brickset page(s), none mention it") }
            }
            cache[sku] = .some(info)
            if info != nil || (fileCache[sku] ?? nil) == nil { fileCache[sku] = .some(info) }  // never drop a set the file has
            try saveSKUCache(fileCache, to: cacheURL)
            log("  [\(n + 1)/\(skus.count)] SKU \(sku): "
                + (info.map { "\($0.itemNumber) \($0.name) (found through \(source))" } ?? "not found -- " + notes.joined(separator: "; ")))
            if blockedBy.count >= 2 && info == nil {
                log("DuckDuckGo and Google both asked for their robot check. Stopped looking up SKUs; the other "
                    + "\(skus.count - n - 1) will be looked up next time.")
                break
            }
            if n + 1 < skus.count { try await page.sleep(delay) }
        }
        return applySKUInfo(purchases, cache)
    }

    /// DuckDuckGo's plain results page for `query`: the Brickset set links on it, or why there are none.
    func duckDuckGoLinks(_ query: String) async throws -> (links: [String], note: String, robotCheck: Bool) {
        try await page.goto(duckDuckGoURL(query: query), timeout: 30)
        for _ in 0..<12 {
            let text = (try? await page.mainText()) ?? ""
            if text.contains("bots use DuckDuckGo too") { return ([], "asked for its robot check", true) }
            let links = bricksetSetLinks(await page.linkHrefs())
            if !links.isEmpty { return (links, "", false) }
            if text.contains("No results") || text.contains("No  results") { return ([], "no results", false) }
            try await page.sleep(0.5)
        }
        return ([], "no Brickset set pages", false)
    }

    /// Google's results for `query`: on its "Web" tab (`webTab`, plain links only), or typed into its
    /// search box like a person (the search address is only a fallback). The Brickset set links, or
    /// why there are none.
    func googleLinks(_ query: String, webTab: Bool) async throws -> (links: [String], note: String, robotCheck: Bool) {
        if webTab {
            try await page.goto(googleWebSearchURL(query: query), timeout: 30)
        } else if !page.currentURL.hasPrefix("https://www.google.") {
            try await page.goto(googleHomeURL, timeout: 30)
        }
        if !webTab, await !page.submitSearch(query) {
            var c = URLComponents(string: "https://www.google.com/search")!
            c.queryItems = [URLQueryItem(name: "q", value: query), URLQueryItem(name: "hl", value: "en")]
            try await page.goto(c.url!.absoluteString, timeout: 30)
        }
        var sites: [String] = []
        var text = ""
        var linkCount = 0
        for _ in 0..<20 {
            text = (try? await page.mainText()) ?? ""
            if page.currentURL.contains("/sorry/") || text.localizedCaseInsensitiveContains("unusual traffic") {
                return ([], "asked for its robot check", true)
            }
            let hrefs = await page.linkHrefs()
            linkCount = hrefs.count
            let links = bricksetSetLinks(hrefs)
            if !links.isEmpty { return (links, "", false) }
            sites = resultSites(hrefs)
            if text.contains("did not match any documents") { break }
            try await page.sleep(0.5)
        }
        return ([], "no Brickset set pages (results from: \(sites.prefix(4).joined(separator: ", ")); "
                + describeSearchPage(url: page.currentURL, html: await page.pageHTML(), text: text, linkCount: linkCount) + ")", false)
    }
}

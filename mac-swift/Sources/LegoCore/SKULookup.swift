import Foundation

// Points History lines like "SKU: 6590870" have no set number or name. Brickset lists each set's
// LEGO item numbers ("NA: 6590870 / EU: 6590869"), so: search Google for "LEGO 6590870
// site:brickset.com", open the Brickset set pages it finds, and take the set number and name
// from the one that lists that SKU. Answers are kept in lego_sku_lookup.json, so each SKU is
// looked up once.

public let skuLookupName = "lego_sku_lookup.json"
/// Bumped when the lookup gets better: "not found" answers from an older version are tried again.
public let skuLookupVersion = 5

/// What Brickset says about a SKU: the set number ("40914"), its name and the page it came from.
public struct SKUInfo: Equatable {
    public var itemNumber: String
    public var name: String
    public var url: String

    public init(itemNumber: String, name: String, url: String) {
        self.itemNumber = itemNumber; self.name = name; self.url = url
    }
}

/// SKU -> what was found, or nil when it was looked up and nothing was found.
public typealias SKUCache = [String: SKUInfo?]

public func loadSKUCache(_ url: URL) -> SKUCache {
    guard let text = try? String(contentsOf: url, encoding: .utf8), let value = try? JSONParser.parse(text),
          case let .object(pairs) = value else { return [:] }
    var cache: SKUCache = [:]
    let version = pairs.first { $0.0 == "__version" }?.1.intValue ?? 1
    for (sku, v) in pairs where sku != "__version" {
        if let number = v["item_number"]?.stringValue, let name = v["name"]?.stringValue {
            cache[sku] = .some(SKUInfo(itemNumber: number, name: name, url: v["url"]?.stringValue ?? ""))
        } else if version >= skuLookupVersion {
            cache[sku] = .some(nil)  // not found by this version (older versions' "not found" are retried)
        }
    }
    return cache
}

public func saveSKUCache(_ cache: SKUCache, to url: URL) throws {
    let pairs = cache.keys.sorted().map { sku -> (String, JSONValue) in
        guard let info = cache[sku] ?? nil else { return (sku, .null) }
        return (sku, .object([("item_number", .string(info.itemNumber)), ("name", .string(info.name)), ("url", .string(info.url))]))
    }
    try atomicWrite(url, text: JSONWriter.write(.object([("__version", .int(skuLookupVersion))] + pairs)))
}

public let googleHomeURL = "https://www.google.com/?hl=en"

/// What gets typed into Google for one SKU: "6439890 site:brickset.com".
public func googleQuery(forSKU sku: String) -> String { "\(sku) site:brickset.com" }

/// The same search as an address (used only when Google's page has no search box).
public func googleSearchURL(forSKU sku: String) -> String {
    var c = URLComponents(string: "https://www.google.com/search")!
    c.queryItems = [URLQueryItem(name: "q", value: googleQuery(forSKU: sku)), URLQueryItem(name: "hl", value: "en")]
    return c.url!.absoluteString
}

/// Google's "Web" results for `query` (udm=14): only the list of links, without the AI answer that
/// can take the place of the results.
public func googleWebSearchURL(query: String) -> String {
    var c = URLComponents(string: "https://www.google.com/search")!
    c.queryItems = [URLQueryItem(name: "q", value: query), URLQueryItem(name: "udm", value: "14"), URLQueryItem(name: "hl", value: "en")]
    return c.url!.absoluteString
}

/// The other sites a results page links to (not the search engine itself), for the log.
func resultSites(_ hrefs: [String]) -> [String] {
    var out: [String] = []
    for href in hrefs {
        let link = redirectTarget(href)
        guard let host = URLComponents(string: link)?.host?.lowercased(), !host.isEmpty,
              !host.contains("google."), !host.contains("gstatic."), !host.hasSuffix("youtube.com"),
              !host.contains("duckduckgo.") else { continue }
        if !out.contains(host) { out.append(host) }
    }
    return out
}

/// For the log, when a search page had no Brickset links: where the browser ended up, the page's
/// title, how many links it had and how its text starts (a consent or robot page shows up here).
func describeSearchPage(url: String, html: String, text: String, linkCount: Int) -> String {
    var place = url
    if let c = URLComponents(string: url), let host = c.host { place = host + c.path }
    var title = ""
    if let g = Rx.search("<title[^>]*>([\\s\\S]*?)</title>", html), let raw = g[1] {
        title = decodeHTMLEntities(raw).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    let start = text.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    return "page \(place.isEmpty ? "?" : place), title \"\(title)\", \(linkCount) link(s), text: \"\(String(start.prefix(120)))\""
}

/// A search on DuckDuckGo's plain results page (the first place the app looks).
public func duckDuckGoURL(query: String) -> String {
    var c = URLComponents(string: "https://html.duckduckgo.com/html/")!
    c.queryItems = [URLQueryItem(name: "q", value: query)]
    return c.url!.absoluteString
}

/// A search engine's redirect link -> where it goes: Google's "/url?q=..." and DuckDuckGo's "/l/?uddg=...".
func redirectTarget(_ href: String) -> String {
    guard let c = URLComponents(string: href) else { return href }
    func value(_ name: String) -> String? {
        guard let v = c.queryItems?.first(where: { $0.name == name })?.value, !v.isEmpty else { return nil }
        return v
    }
    // Google's links can be "/url?q=<link>" or "/url?esrc=s&q=&rct=j&sa=U&url=<link>" (an empty q
    // first), so take whichever one has the link.
    if c.path == "/url", let t = value("url") ?? value("q") { return t }
    if let t = value("uddg") { return t }
    return href
}

/// The Brickset set pages among a results page's links, in order, without repeats. Search engines'
/// redirect links (Google's "/url?q=...", DuckDuckGo's "/l/?uddg=...") are followed.
public func bricksetSetLinks(_ hrefs: [String]) -> [String] {
    var out: [String] = []
    for href in hrefs {
        var link = redirectTarget(href)
        if link.hasPrefix("//") { link = "https:" + link }
        guard let g = Rx.match("^https?://(?:www\\.)?brickset\\.com(/sets/[0-9A-Za-z]+-\\d+(?:/[^?#]*)?)", link), let path = g[1]
        else { continue }
        let clean = "https://brickset.com" + path
        if !out.contains(clean) { out.append(clean) }
    }
    return out
}

/// Reads a Brickset set page. Returns the set number (without Brickset's "-1"), the name and
/// `url`, but only when the page mentions `sku`: in its LEGO item numbers, or anywhere else on the
/// page (some pages, often gifts with purchase, have no LEGO item numbers field).
public func parseBricksetSetPage(_ html: String, sku: String, url: String) -> SKUInfo? {
    func field(_ label: String) -> String? {
        guard let g = Rx.search("<dt>\\s*" + Rx.escape(label) + "\\s*</dt>\\s*<dd[^>]*>([\\s\\S]*?)</dd>", html), let raw = g[1]
        else { return nil }
        let text = Rx.compile("<[^>]+>").stringByReplacingMatches(in: raw, range: NSRange(location: 0, length: (raw as NSString).length), withTemplate: " ")
        return decodeHTMLEntities(text).components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    }
    let mentions = { (text: String) in Rx.search("(?<!\\d)" + Rx.escape(sku) + "(?!\\d)", text) != nil }
    let pageText = Rx.compile("<[^>]+>").stringByReplacingMatches(in: html, range: NSRange(location: 0, length: (html as NSString).length), withTemplate: " ")
    guard field("LEGO item numbers").map(mentions) == true || mentions(pageText),
          let number = field("Number"), let name = field("Name"), !number.isEmpty, !name.isEmpty else { return nil }
    let setNumber = Rx.match("^(.+?)-\\d+$", number)?[1] ?? number
    return SKUInfo(itemNumber: setNumber ?? number, name: name, url: url)
}

/// "&amp;", "&#39;", "&#x2019;" and the like, for text taken from HTML.
func decodeHTMLEntities(_ s: String) -> String {
    guard s.contains("&") else { return s }
    let named = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " ", "trade": "\u{2122}", "reg": "\u{00AE}"]
    let ns = s as NSString
    var out = ""
    var last = 0
    for m in Rx.compile("&(#x[0-9A-Fa-f]+|#\\d+|[A-Za-z]+);").matches(in: s, range: NSRange(location: 0, length: ns.length)) {
        out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
        let code = ns.substring(with: m.range(at: 1))
        var replacement: String?
        if code.hasPrefix("#x"), let v = UInt32(code.dropFirst(2), radix: 16), let u = Unicode.Scalar(v) { replacement = String(Character(u)) }
        else if code.hasPrefix("#"), let v = UInt32(code.dropFirst()), let u = Unicode.Scalar(v) { replacement = String(Character(u)) }
        else { replacement = named[code] }
        out += replacement ?? ns.substring(with: m.range)
        last = m.range.location + m.range.length
    }
    return out + ns.substring(from: last)
}

/// Items with only a SKU (no set number or name) get the set number, name and Brickset page
/// from the lookup answers.
public func applySKUInfo(_ purchases: [InsidersPurchase], _ cache: SKUCache) -> [InsidersPurchase] {
    purchases.map { p in
        var p = p
        for i in p.invoices.indices {
            for j in p.invoices[i].items.indices {
                let item = p.invoices[i].items[j]
                guard let sku = item.sku, item.itemNumber == nil, item.name == nil, let info = cache[sku] ?? nil else { continue }
                p.invoices[i].items[j].itemNumber = info.itemNumber
                p.invoices[i].items[j].name = info.name
                p.invoices[i].items[j].bricksetURL = info.url.isEmpty ? nil : info.url  // receipt answers have no page
            }
        }
        return p
    }
}

/// The SKUs that still need a lookup: only-a-SKU lines, not asked before (or, with `retryNotFound`,
/// asked before without an answer). In order of first appearance.
public func skusToLookUp(_ purchases: [InsidersPurchase], _ cache: SKUCache, retryNotFound: Bool) -> [String] {
    var out: [String] = []
    for item in purchases.flatMap(\.items) {
        guard let sku = item.sku, item.itemNumber == nil, item.name == nil, !out.contains(sku) else { continue }
        if let known = cache[sku] {
            if known != nil || !retryNotFound { continue }
        }
        out.append(sku)
    }
    return out
}

/// Downloads a page's HTML (Brickset set pages), presenting as Safari.
public func fetchPageHTML(_ url: URL) async throws -> String {
    var request = URLRequest(url: url, timeoutInterval: 30)
    request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15",
                     forHTTPHeaderField: "User-Agent")
    let (data, response) = try await URLSession.shared.data(for: request)
    if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
        throw ScraperError("\(url.host ?? "page") answered \(http.statusCode)")
    }
    return String(decoding: data, as: UTF8.self)
}

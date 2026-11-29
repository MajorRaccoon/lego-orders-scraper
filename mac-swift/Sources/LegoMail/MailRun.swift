import Foundation
import LegoCore

/// File names used by the Mail reader. Kept apart from the LEGO.com scraper's lego_orders.*
/// so the two never overwrite each other. Same formats, so the same tools read both.
public let mailJSONName = "lego_mail_orders.json"
public let mailCSVName = "lego_mail_orders.csv"
public let mailHTMLName = "lego_mail_orders.html"

public struct MailRunOptions {
    public var mailFolder: URL
    public var jsonURL: URL
    public var csvURL: URL
    /// nil = no HTML report.
    public var htmlURL: URL?
    public var since: SimpleDate?
    public var includeTracking = true
    /// Ignore orders saved by an earlier run (normally they're kept if their emails are gone).
    public var fresh = false
    public var saveTextDir: URL?
    /// Optional folder of receipt PDFs saved from Mail (File > Save Attachments), read as receipts.
    public var receiptFolder: URL?
    /// "Exclude orders with 0 item(s)": leave orders with no items out of the JSON, CSV and HTML.
    public var excludeEmptyOrders = false
    /// "Save receipt SKUs for Insiders points" (off unless turned on): add each PDF receipt's
    /// Article -> set number and name to lego_sku_lookup.json in the output folder, where the
    /// LEGO.com app's Insiders points mode looks SKUs up before searching the web.
    public var saveReceiptSKUs = false

    public init(mailFolder: URL, outputDir: URL, makeHTML: Bool = true) {
        self.mailFolder = mailFolder
        jsonURL = outputDir.appendingPathComponent(mailJSONName)
        csvURL = outputDir.appendingPathComponent(mailCSVName)
        htmlURL = makeHTML ? outputDir.appendingPathComponent(mailHTMLName) : nil
    }
}

/// True for an order whose number starts with "T" (a LEGO.com order, e.g. T514535382).
public func isTOrder(_ order: LegoOrder) -> Bool { order.orderNumber.hasPrefix("T") }

public struct MailRunError: Error, CustomStringConvertible {
    public let description: String
}

/// One complete run: read the mail, build the orders, write JSON + CSV (+ HTML). Blocking; call
/// it off the main thread. Returns the orders written.
@discardableResult
public func runMailImport(_ o: MailRunOptions, stop: StopFlag = StopFlag(), log: (String) -> Void = { _ in }) throws -> [LegoOrder] {
    if let problem = checkMailAccess(o.mailFolder) { throw MailRunError(description: problem.description) }
    let started = Date()
    let scan = scanMail(MailScanOptions(folder: o.mailFolder, since: o.since, saveTextDir: o.saveTextDir), stop: stop, log: log)
    if stop.requested { throw CancellationError() }
    var emails = scan.emails
    if let folder = o.receiptFolder {
        emails += scanReceiptFolder(folder, saveTextDir: o.saveTextDir, stop: stop, log: log)
        if stop.requested { throw CancellationError() }
    }

    if o.saveReceiptSKUs { saveReceiptSKUsForInsiders(emails, folder: o.jsonURL.deletingLastPathComponent(), log: log) }
    var orders = buildOrders(from: emails)
    // Only LEGO.com orders, whose numbers start with "T". Orders saved under a receipt or store
    // transaction number instead (LEGO Store purchases, receipts whose PDF wasn't read) are left out.
    let notT = orders.filter { !isTOrder($0) }
    if !notT.isEmpty {
        orders.removeAll { !isTOrder($0) }
        let shown = notT.prefix(10).map(\.orderNumber).joined(separator: ", ")
        log("Left out \(notT.count) order(s) without a LEGO.com order number (T...): \(shown)\(notT.count > 10 ? ", ..." : "").")
    }
    if let since = o.since {
        let before = orders.count
        orders = orders.filter { !isBeforeSinceDate($0, since) }
        if before != orders.count { log("Left out \(before - orders.count) order(s) placed before \(since).") }
    }

    var previous: [LegoOrder] = []
    if !o.fresh, FileManager.default.fileExists(atPath: o.jsonURL.path) {
        do { previous = try loadOrders(o.jsonURL) } catch { log("  (couldn't read the earlier \(o.jsonURL.lastPathComponent), starting fresh: \(error))") }
        previous.removeAll { !isTOrder($0) }  // e.g. store receipts saved by an earlier version
    }
    var all = mergeMailOrders(orders, previous: previous)
    let kept = all.count - orders.count
    if kept > 0 { log("Kept \(kept) order(s) from the earlier run that weren't found in the mail this time.") }
    if o.excludeEmptyOrders {
        let empty = all.filter { $0.items.isEmpty }
        if !empty.isEmpty {
            all.removeAll { $0.items.isEmpty }
            let shown = empty.prefix(10).map(\.orderNumber).joined(separator: ", ")
            log("Left out \(empty.count) order(s) with 0 items (\"Exclude orders with 0 item(s)\" is on): "
                + "\(shown)\(empty.count > 10 ? ", ..." : "").")
        }
    }

    try FileManager.default.createDirectory(at: o.jsonURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    try writeOutputs(all, json: o.jsonURL, csv: o.csvURL, quiet: true, includeTracking: o.includeTracking, log: log)
    var written = [o.jsonURL.lastPathComponent, o.csvURL.lastPathComponent]
    if let html = o.htmlURL {
        let rows = dedupeOrders(o.includeTracking ? all : withoutTracking(all))
        try atomicWrite(html, text: renderOrdersHTML(rows, title: "LEGO Orders from Apple Mail"))
        written.append(html.lastPathComponent)
    }

    let withItems = all.filter { !$0.items.isEmpty }.count
    log("")
    for order in orders {
        let itemsText = order.items.isEmpty ? "no items found in its emails" : "\(order.items.count) item(s)"
        let total = order.total.map { "$\($0)" } ?? "total unknown"
        log("  \(order.orderNumber)  \(order.orderDate ?? "date unknown")  \(order.status ?? "-")  \(total)  \(itemsText)")
    }
    log("\nWrote \(written.joined(separator: ", ")): \(all.count) order(s), \(withItems) with item detail. "
        + String(format: "(%.1f s)", Date().timeIntervalSince(started)))
    if all.count > withItems {
        log("Some orders have no items: their confirmation email may be missing, or in a layout this app "
            + "doesn't read yet. Turn on \"Save matched emails for troubleshooting\" and send the files to get it fixed.")
    }
    return all
}

/// Base name of the troubleshooting folders: matched-emails-1, matched-emails-2, ...
public let matchedEmailsFolderPrefix = "matched-emails-"

/// The next free numbered folder in `parent`: matched-emails-1 the first time, then one more than
/// the highest number already there, so each run gets its own folder and the newest has the highest number.
public func nextMatchedEmailsFolder(in parent: URL) -> URL {
    let names = (try? FileManager.default.contentsOfDirectory(atPath: parent.path)) ?? []
    let used = names.compactMap { name -> Int? in
        guard name.hasPrefix(matchedEmailsFolderPrefix) else { return nil }
        return Int(name.dropFirst(matchedEmailsFolderPrefix.count))
    }
    return parent.appendingPathComponent("\(matchedEmailsFolderPrefix)\((used.max() ?? 0) + 1)", isDirectory: true)
}


/// Adds the receipts' Article -> set answers to lego_sku_lookup.json (the LEGO.com app's Insiders
/// points SKU answers), without replacing answers already there.
func saveReceiptSKUsForInsiders(_ emails: [LegoEmail], folder: URL, log: (String) -> Void) {
    let url = folder.appendingPathComponent(skuLookupName)
    var cache = loadSKUCache(url)
    var added = 0
    for email in emails {
        for (sku, info) in email.receiptArticles where (cache[sku] ?? nil) == nil {
            cache[sku] = .some(info)
            added += 1
        }
    }
    let total = Set(emails.flatMap { $0.receiptArticles.keys }).count
    guard added > 0 else { log("Receipt SKUs: \(total) found on receipts, all already in \(skuLookupName)."); return }
    do {
        try saveSKUCache(cache, to: url)
        log("Receipt SKUs: saved \(added) new SKU(s) (of \(total) on receipts) in \(skuLookupName), for Insiders points in the LEGO.com app.")
    } catch {
        log("Receipt SKUs: couldn't save \(skuLookupName): \(error)")
    }
}

import AppKit
import LegoCore
import LegoWebKit
import SwiftUI

/// App state: options, the running scrape, the log, and the result files.
@MainActor
final class AppModel: ObservableObject {
    enum Phase { case idle, running, waitingForLogin, stopping }
    /// What a run fetches: the order history, or the LEGO Insiders Points History purchases.
    enum FetchMode: String { case orders, insiders }

    struct LogLine: Identifiable { let id: Int; let text: String }

    @Published var phase: Phase = .idle
    @Published var log: [LogLine] = []
    @Published var status = "Ready. Click Start to fetch your LEGO orders."
    @Published var reportExists = false

    // Options (saved between launches, except "Refetch everything", which is off at every launch)
    // "Only orders placed on or after": kept separately for each mode (see sinceSettings).
    @Published var useSinceDate: Bool { didSet { defaults.set(useSinceDate, forKey: sinceKey("useSinceDate")) } }
    @Published var sinceDate: Date { didSet { defaults.set(sinceDate, forKey: sinceKey("sinceDate")) } }
    @Published var maxOrdersText: String { didSet { defaults.set(maxOrdersText, forKey: "maxOrders") } }
    @Published var fresh = false
    @Published var leaveOutTracking: Bool { didSet { defaults.set(leaveOutTracking, forKey: "leaveOutTracking") } }
    @Published var makeHTML: Bool { didSet { defaults.set(makeHTML, forKey: "makeHTML") } }
    @Published var delay: Double { didSet { defaults.set(delay, forKey: "delay") } }
    @Published var loadMoreDelay: Double { didSet { defaults.set(loadMoreDelay, forKey: "loadMoreDelay") } }
    @Published var loadMoreFinalWait: Double { didSet { defaults.set(loadMoreFinalWait, forKey: "loadMoreFinalWait") } }
    @Published var savePageText: Bool { didSet { defaults.set(savePageText, forKey: "savePageText") } }
    @Published var clearLogFile: Bool { didSet { defaults.set(clearLogFile, forKey: "clearLogFile") } }
    @Published var lookUpSKUs: Bool { didSet { defaults.set(lookUpSKUs, forKey: "lookUpSKUs") } }
    @Published var useSKULookupFile: Bool { didSet { defaults.set(useSKULookupFile, forKey: "useSKULookupFile") } }
    @Published var fetchMode: FetchMode {
        didSet {
            defaults.set(fetchMode.rawValue, forKey: "fetchMode")
            let since = Self.sinceSettings(fetchMode, defaults)
            useSinceDate = since.0
            sinceDate = since.1
            refreshFiles()
            if !isBusy { goToStartPage() }  // show the page this mode reads
        }
    }
    /// Where the JSON, CSV and HTML files are saved ("Save files to"). Defaults to dataDir.
    @Published var outputDir: URL {
        didSet {
            defaults.set(outputDir.path, forKey: "outputDir")
            renameOldCSV(csvURL)
            refreshFiles()
        }
    }

    let page = WebKitPage()
    private let defaults = UserDefaults.standard
    private var task: Task<Void, Never>?
    private var stopFlag = StopFlag()
    private var loginConfirmed = false
    private var lineCounter = 0

    /// ~/Library/Application Support/LEGO Order Scraper (same folder the other versions use).
    static let defaultDataDir: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("LEGO Order Scraper", isDirectory: true)
    let dataDir = AppModel.defaultDataDir
    var jsonURL: URL { outputDir.appendingPathComponent(fetchMode == .insiders ? insidersJSONName : "lego_orders.json") }
    var csvURL: URL { outputDir.appendingPathComponent(fetchMode == .insiders ? insidersCSVName : "lego_orders.csv") }
    var htmlURL: URL { outputDir.appendingPathComponent(fetchMode == .insiders ? insidersHTMLName : "lego_orders.html") }
    var isDefaultOutputDir: Bool { outputDir.standardizedFileURL.path == dataDir.standardizedFileURL.path }
    /// The folder for display, with the home folder shortened to "~".
    var outputDirDisplay: String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let path = outputDir.path
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }
    let logFile: URL = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Logs/LEGO Order Scraper.log")

    init() {
        let d = UserDefaults.standard
        let mode = d.string(forKey: "fetchMode").flatMap(FetchMode.init(rawValue:)) ?? .orders
        let since = Self.sinceSettings(mode, d)
        useSinceDate = since.0
        sinceDate = since.1
        maxOrdersText = d.string(forKey: "maxOrders") ?? ""
        makeHTML = d.object(forKey: "makeHTML") as? Bool ?? true
        leaveOutTracking = d.object(forKey: "leaveOutTracking") as? Bool ?? false
        delay = d.object(forKey: "delay") as? Double ?? 1.5
        loadMoreDelay = d.object(forKey: "loadMoreDelay") as? Double ?? 1.2
        loadMoreFinalWait = d.object(forKey: "loadMoreFinalWait") as? Double ?? 5.0
        savePageText = d.object(forKey: "savePageText") as? Bool ?? false
        clearLogFile = d.object(forKey: "clearLogFile") as? Bool ?? false
        fetchMode = mode
        lookUpSKUs = d.object(forKey: "lookUpSKUs") as? Bool ?? true
        useSKULookupFile = d.object(forKey: "useSKULookupFile") as? Bool ?? true
        outputDir = d.string(forKey: "outputDir").map { URL(fileURLWithPath: $0, isDirectory: true) } ?? AppModel.defaultDataDir
        try? FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
        renameOldCSV(csvURL)
        refreshFiles()
        page.webView.load(URLRequest(url: URL(string: startURL)!))
    }

    var isBusy: Bool { phase != .idle }

    /// The since-date settings of each mode: orders default to the usual since date, Insiders
    /// points to 1/1/2010 so every purchase is read.
    static func sinceSettings(_ mode: FetchMode, _ d: UserDefaults) -> (Bool, Date) {
        let prefix = mode == .insiders ? "insiders." : ""
        let fallback = mode == .insiders ? insidersDefaultSinceDate : defaultSinceDate
        return (d.object(forKey: prefix + "useSinceDate") as? Bool ?? true,
                d.object(forKey: prefix + "sinceDate") as? Date ?? fallback.toDate())
    }

    private func sinceKey(_ key: String) -> String { fetchMode == .insiders ? "insiders." + key : key }

    /// The page each mode reads: My Orders, or the Insiders Points History.
    var startURL: String { fetchMode == .insiders ? insidersPurchasesURL : ordersURL }

    // MARK: Log

    func append(_ message: String) {
        for line in message.components(separatedBy: "\n") {
            lineCounter += 1
            log.append(LogLine(id: lineCounter, text: line))
        }
        if log.count > 5000 { log.removeFirst(log.count - 5000) }
        writeToLogFile(message + "\n")
    }

    /// Starts this run's part of the log file. With "Clear log file" on, the file is emptied first,
    /// so it holds only this run.
    private func startLogFile(_ stamp: String) {
        if clearLogFile {
            try? FileManager.default.createDirectory(at: logFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? Data().write(to: logFile)
            writeToLogFile("===== \(stamp) =====\n")
        } else {
            writeToLogFile("\n===== \(stamp) =====\n")
        }
    }

    private func writeToLogFile(_ s: String) {
        try? FileManager.default.createDirectory(at: logFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let h = try? FileHandle(forWritingTo: logFile) {
            h.seekToEndOfFile(); h.write(Data(s.utf8)); try? h.close()
        } else {
            try? Data(s.utf8).write(to: logFile)
        }
    }

    var logText: String { log.map(\.text).joined(separator: "\n") }

    // MARK: Run

    func start() {
        guard phase == .idle else { return }
        let trimmed = maxOrdersText.trimmingCharacters(in: .whitespaces)
        var maxOrders: Int?
        if !trimmed.isEmpty {
            guard let n = Int(trimmed), n > 0 else {
                status = "\"Max orders\" must be a whole number above 0, or blank for all orders."
                return
            }
            maxOrders = n
        }

        do {
            try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)
        } catch {
            status = "Can't use the folder \(outputDirDisplay): \(error.localizedDescription) Choose another one."
            return
        }
        if fetchMode == .insiders { startInsiders(maxPurchases: maxOrders); return }
        var o = ScrapeOptions(jsonURL: jsonURL, csvURL: csvURL, htmlURL: makeHTML ? htmlURL : nil)
        o.maxOrders = maxOrders
        o.sinceDate = useSinceDate ? SimpleDate(sinceDate) : nil
        o.fresh = fresh
        o.includeTracking = !leaveOutTracking
        o.delay = max(0, delay)
        o.loadMoreDelay = max(0, loadMoreDelay)
        o.loadMoreFinalWait = max(0, loadMoreFinalWait)

        let stamp = ISO8601DateFormatter().string(from: Date())
        page.debugDir = savePageText ? dataDir.appendingPathComponent("page-text/\(stamp)") : nil
        stopFlag = StopFlag()
        log = []
        phase = .running
        status = "Running..."
        startLogFile(stamp)
        append("LEGO Order Scraper (native) v\(legoSwiftVersion)")
        append(o.sinceDate.map { "Since date: \($0) (turn off \"Only orders since\" for every order)" }
               ?? "Since date: none (fetching all orders)")

        let scraper = Scraper(page: page, stop: stopFlag, log: { [weak self] in self?.append($0) },
                              waitForLogin: { [weak self] in try await self?.waitForUserLogin() })
        task = Task { [weak self] in
            let activity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated, .idleSystemSleepDisabled], reason: "Fetching LEGO orders")
            defer { ProcessInfo.processInfo.endActivity(activity) }
            do {
                let orders = try await scraper.run(o)
                let withItems = orders.filter { !$0.items.isEmpty }.count
                self?.status = self?.stopFlag.requested == true
                    ? "Stopped. Progress is saved; click Start to continue."
                    : "Done: \(orders.count) order(s), \(withItems) with item detail."
            } catch is CancellationError {
                self?.status = "Stopped. Progress is saved; click Start to continue."
            } catch {
                self?.append("\nERROR: \(error)")
                self?.status = "Something went wrong: \(error)"
            }
            self?.phase = .idle
            self?.task = nil
            self?.fresh = false
            self?.refreshFiles()
        }
    }

    /// A run in "Insiders points" mode: reads every Points History page (newest first).
    private func startInsiders(maxPurchases: Int?) {
        var o = InsidersOptions(jsonURL: jsonURL, csvURL: csvURL, htmlURL: makeHTML ? htmlURL : nil)
        o.maxPurchases = maxPurchases
        o.lookUpSKUs = lookUpSKUs
        o.useSKULookupFile = useSKULookupFile
        o.skuCacheURL = outputDir.appendingPathComponent(skuLookupName)
        o.sinceDate = useSinceDate ? SimpleDate(sinceDate) : nil
        o.fresh = fresh
        o.delay = max(0, delay)

        let stamp = ISO8601DateFormatter().string(from: Date())
        page.debugDir = savePageText ? dataDir.appendingPathComponent("page-text/\(stamp)") : nil
        stopFlag = StopFlag()
        log = []
        phase = .running
        status = "Running..."
        startLogFile(stamp)
        append("LEGO Order Scraper (native) v\(legoSwiftVersion) -- LEGO Insiders points")
        append(o.sinceDate.map { "Since date: \($0) (turn off \"Only orders since\" for every purchase)" }
               ?? "Since date: none (reading every purchase)")

        let scraper = InsidersScraper(page: page, stop: stopFlag, log: { [weak self] in self?.append($0) },
                                      waitForLogin: { [weak self] in try await self?.waitForUserLogin() })
        task = Task { [weak self] in
            let activity = ProcessInfo.processInfo.beginActivity(
                options: [.userInitiated, .idleSystemSleepDisabled], reason: "Fetching LEGO Insiders purchases")
            defer { ProcessInfo.processInfo.endActivity(activity) }
            do {
                let purchases = try await scraper.run(o)
                let points = purchases.reduce(0) { $0 + $1.points }
                self?.status = self?.stopFlag.requested == true
                    ? "Stopped. What was read is saved; click Start to continue."
                    : "Done: \(purchases.count) purchase(s), \(points) points."
            } catch is CancellationError {
                self?.status = "Stopped. What was read is saved; click Start to continue."
            } catch {
                self?.append("\nERROR: \(error)")
                self?.status = "Something went wrong: \(error)"
            }
            self?.phase = .idle
            self?.task = nil
            self?.fresh = false
            self?.refreshFiles()
        }
    }

    /// Called by the scraper when LEGO.com shows us signed out. Returns once the user has
    /// clicked "I've logged in, continue", or we can see their order list.
    private func waitForUserLogin() async throws {
        phase = .waitingForLogin
        status = "Log in to LEGO.com in the browser on the right."
        loginConfirmed = false
        defer { if phase == .waitingForLogin { phase = .running; status = "Running..." } }
        while !loginConfirmed {
            try await Task.sleep(nanoseconds: 1_000_000_000)
            if page.currentURL.contains("/member/orders") || page.currentURL.contains("/insiders/account"),
               await !page.isSignedOut(), let text = try? await page.mainText(),
               text.contains("Order Number:") || text.contains("Points History") {
                append("Signed in -- continuing.")
                return
            }
        }
    }

    func confirmLoggedIn() { loginConfirmed = true }

    /// First click: finish the current step, save, stop. Second click: stop immediately.
    func stop() {
        switch phase {
        case .running:
            stopFlag.request()
            phase = .stopping
            status = "Stopping after the current step... (click Stop again to stop right away)"
            append("\nStop requested -- finishing the current step and saving. Click Stop again to stop right away.")
        case .waitingForLogin, .stopping:
            stopFlag.request()
            task?.cancel()
            status = "Stopping now..."
        case .idle:
            break
        }
    }

    // MARK: Files and login

    func refreshFiles() { reportExists = FileManager.default.fileExists(atPath: htmlURL.path) }

    func openReport() { NSWorkspace.shared.open(htmlURL) }

    func openDataFolder() { NSWorkspace.shared.activateFileViewerSelecting([jsonURL, csvURL, htmlURL].filter {
        FileManager.default.fileExists(atPath: $0.path) }.ifEmpty([outputDir])) }

    /// "Browse...": pick the folder the files are saved in.
    func chooseOutputFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "Choose where to save the LEGO order files (JSON, CSV and HTML)."
        panel.directoryURL = FileManager.default.fileExists(atPath: outputDir.path) ? outputDir : dataDir
        if panel.runModal() == .OK, let url = panel.url {
            outputDir = url
            append("Files will be saved in \(outputDirDisplay)")
        }
    }

    func resetOutputFolder() { outputDir = dataDir }

    func openLog() { NSWorkspace.shared.open(logFile) }

    func copyLog() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(logText, forType: .string)
    }

    func forgetLogin() {
        Task {
            await page.forgetLogin()
            append("Saved LEGO.com login removed. You'll be asked to log in on the next run.")
            page.webView.load(URLRequest(url: URL(string: startURL)!))
        }
    }

    func goToStartPage() { page.webView.load(URLRequest(url: URL(string: startURL)!)) }
}

private extension Array {
    func ifEmpty(_ fallback: [Element]) -> [Element] { isEmpty ? fallback : self }
}

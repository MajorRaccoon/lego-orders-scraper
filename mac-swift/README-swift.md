# LEGO Order Scraper — native Mac app (Swift)

A native macOS app written in Swift/SwiftUI. It replaces the Python-based Mac app in `mac-app/`.

- **No Python, no Chromium download.** The built-in browser uses WebKit, the same engine as Safari.
- **Log in inside the app.** LEGO.com appears on the right side of the window. Your login is remembered between runs.
- **Same results as the command line.** It writes the same `lego_orders.json`, `lego_orders.csv` and `lego_orders.html`, byte for byte. You can switch between versions, and a run in one picks up where the other left off.

## Build it (once)

Needs a Mac with Xcode (or the Xcode command-line tools: `xcode-select --install`) and macOS 13 or newer.

```bash
cd mac-swift
./build_app.sh
```

This runs the tests, then builds `mac-swift/dist/LEGO Order Scraper.app` (works on Apple Silicon and Intel) and a zip of it. Drag **the `.app`** to Applications.

## Use it

1. Double-click **LEGO Order Scraper**.
2. Pick your options on the left. The defaults are orders since 02/01/2024, with an HTML report.
3. Click **Start**.
4. **First time only:** log in to LEGO.com in the browser on the right. The app continues by itself once your order list appears, or you can click **"I've logged in, continue"**.
5. Watch progress in the log at the bottom. When it's done, click **Open HTML report** or **Show files in Finder**.

**Save files to** (top of the window) shows where the JSON, CSV and HTML files go. Click **Browse…** to choose another folder, or **Use default** to go back. Saved progress lives with the files, so a new folder starts fresh.

**Stop** finishes the current order, saves and stops. Clicking it again stops right away. Progress is saved after every order, so **Start** picks up where it left off.

| What | Where |
|---|---|
| Your orders (JSON, CSV, HTML) | `~/Library/Application Support/LEGO Order Scraper/`, or the folder you chose under **Save files to** |
| Log | `~/Library/Logs/LEGO Order Scraper.log` |
| Saved LEGO login | WebKit's storage for this app. Remove it with **Forget saved LEGO login**. |

Options that match the command line: the since-date box is `--since-date`, **Max orders** is `--max-orders`, **Refetch everything** is `--fresh`, **Save files to** is `--output-dir`, **Also make an HTML report** off is `--no-html`, **Leave out tracking numbers** is `--no-tracking`, and **Advanced** has the three wait times (`--delay`, `--load-more-delay`, `--load-more-final-wait`). `--cookie-source` isn't needed because you log in inside the app.

Also under **Advanced**:
- **Save page text for troubleshooting**: see [If orders come out wrong](#if-orders-come-out-wrong).
- **Clear log file** (off by default): empties the log file when you click **Start**, so it holds only that run.

## LEGO Insiders points

(The Windows app, the web UI and the command line have it too: **What to fetch** on the page, or `--insiders`. Same files and logic.)

Switch **Fetch** at the top of the window to **Insiders points** to read your LEGO Insiders **Points History** (lego.com → Account → Points History → Purchases Made) instead of the order history:

- **Every purchase that earned points**, both online orders (`WEB_T…`, with their order number) and LEGO Store purchases (`LBR_…`), which the order history doesn't have.
- **Each purchase's invoices** and the points each item earned. Items have a set number and name, or LEGO's article number (SKU).
- **No prices.** The page shows points, not prices. Points are added once an order ships.
- **Choosing the mode switches the browser** to that mode's page: **Points History** for Insiders points, **My Orders** for Orders.
- **Every page, newest first.** The app clicks through the pages (1, 2, 3 …), saving after each one.
  - **Later runs stop early** at the first page that only has purchases saved before. They do that only once an earlier run has read all the way back (to the last page, or to an earlier "on or after" date). The app remembers how far back it has read in `lego_insiders_progress.json`.
  - **Refetch everything** reads every page again.
- **"Only purchases made on or after"** has its own date in this mode, **1/1/2010** by default, so every purchase is read. **Max orders** applies to purchases.
- **Saved as** `lego_insiders_purchases.json`, `.csv` (one row per item) and `.html` (points by year, and every purchase with its items), next to the order files.
- **SKU-only lines get their set number and name** when **Look up SKUs on Brickset (via DuckDuckGo and Google)** is on (the default):
  - **How:** for each SKU, the app searches in its own browser, in this order, until one works:
    1. DuckDuckGo for `"6590870" site:brickset.com`, with the SKU in quotes so only exact matches count;
    2. DuckDuckGo without the quotes;
    3. Google's **Web** results (plain links only, without Google's AI answer);
    4. Google with `-ai` added, typed into its search box.

    It opens up to 8 Brickset set pages per search and keeps the one that lists the SKU. The CSV gets a `brickset_url` column, and the report links each name to its Brickset page.
  - **Once per SKU:** answers go in `lego_sku_lookup.json`, so later runs only search new SKUs. **Refetch everything** also retries the ones not found before, and so does a new app version that searches better.
  - **The log** says, for every SKU not found, what each search found. If Google gives no Brickset pages, it says what page Google showed (its title and first words), so a consent page or robot check stands out.
  - **Robot checks:** once Google shows its "not a robot" check, the app stops asking Google for that SKU. It stops looking up SKUs when both DuckDuckGo and Google show one, and does the rest next run. You can answer a check in the browser panel and run again.
  - **Not looked up:** lines that already have a name, such as parts and boxes ("BRICK 1X3"). They aren't sets, so they're not on Brickset. Some SKUs aren't on Brickset at all; no search finds those.
- **Use LEGO SKU lookup file (if available)** (on by default) controls whether the answers already in `lego_sku_lookup.json` are used:
  - **On:** known SKUs are filled in from the file, and only the others are searched. This works even with **Look up SKUs** off: the file's answers are used without searching.
  - **Off:** the file's answers aren't used, and every SKU is looked up again. New answers are still added to the file, and "not found" never replaces a set number the file already has.
- **No web search for receipt SKUs:** in **LEGO Mail Orders**, turn on **Save receipt SKUs for Insiders points** (off by default) and run it once. It saves the Article (SKU) → set number and name from your PDF receipts into the same `lego_sku_lookup.json`. With both apps saving to the same folder, those SKUs are known without searching.

## If orders come out wrong

The app reads the same page text as the Python scraper, but through Safari's engine instead of Chrome's, so a page could occasionally read slightly differently. To help fix it:

1. Turn on **Advanced → Save page text for troubleshooting**.
2. Run again.
3. Send the files from the `page-text` folder inside the data folder. They contain your order details, so share them only with someone you trust.

## Giving it to someone else

**The `.app` is all they need.** It contains only the program, its icon and its settings file, and uses only libraries built into macOS. There's no Python and no Chromium, and none of your data or login is inside it.

- **Send the zip**, `mac-swift/dist/LEGO-Order-Scraper-native-mac.zip` (under 1 MB), rather than the bare `.app`. A `.app` is really a folder, and email or cloud drives can break it. AirDrop handles the `.app` fine.
- **They need** macOS 13 (Ventura) or newer, on any Mac (Apple Silicon or Intel).
- **Each person logs in** with their own LEGO account. Their orders are saved in their own `~/Library/Application Support/LEGO Order Scraper/`.

### The first time they open it

The app isn't notarized by Apple (that needs a paid Apple developer account), so macOS blocks it the first time:

1. Unzip it and drag **LEGO Order Scraper.app** to Applications.
2. Double-click it. When macOS says it can't verify the app, click **Done** (don't click Move to Trash).
3. Open **System Settings → Privacy & Security**, scroll down to **Security**, and click **Open Anyway** next to "LEGO Order Scraper was blocked…".
4. Confirm with your password or Touch ID, then click **Open Anyway** again.

After that it opens normally. The old shortcut (right-click → **Open**) no longer works on macOS 15 (Sequoia) and later; it still works on macOS 13 and 14.

Or, in Terminal, remove the download "quarantine" flag that macOS uses to block the app:

```bash
xattr -dr com.apple.quarantine "/Applications/LEGO Order Scraper.app"
```

## For developers

```
mac-swift/
  Package.swift
  Sources/LegoCore/            parsing, merge/dedupe, JSON/CSV/HTML writers, scraping flow (no UI)
  Sources/LegoWebKit/          WebKitPage: drives WKWebView for the scraper (shared with the iPhone/iPad app)
  Sources/LegoOrderScraperApp/ the SwiftUI window
  Sources/lego-parity/         small CLI used by lego-tests to compare Swift output with Python's
  Tests/LegoCoreTests/         unit tests (ports of the Python tests + full runs against a fake LEGO.com)
  build_app.sh                 tests, universal release build, .app bundle, icon, ad-hoc signing, zip
```

- Run the unit tests: `cd mac-swift && swift test`
- Check that Swift and Python agree byte for byte: `python3 lego-tests/tests/test_swift_parity.py` (also part of `lego-tests/run_tests.py`).
- Run from source without bundling: `swift run LegoOrderScraperApp`
- Self-check without clicking anything: `LEGO_SELFCHECK=/tmp/check "dist/LEGO Order Scraper.app/Contents/MacOS/LEGO Order Scraper"`. It loads LEGO.com, saves `window.png`, `page.png`, `state.txt`, `main-text.txt` and `main.html` into that folder, then quits. Add `LEGO_SELFCHECK_URL=<url>` to load a specific page, such as one order's detail page, instead of My Orders.
- If LEGO changes its pages, fix the parser in **both** `lego_orders_scraper.py` and `Sources/LegoCore/Parsing.swift`. The parity test catches any mismatch.
- Bump `legoSwiftVersion` in `Sources/LegoCore/Models.swift` on every change.
- The icon is `Resources/icon.png` (red 3×2 brick); LEGO Mail Orders uses `Resources/icon-mail.png` (blue 2×2). `mac-app/make_icon.py` draws both.

# LEGO Mail Orders — read your LEGO orders from Apple Mail

A native Mac app (Swift/SwiftUI) that finds your LEGO Shop emails in **Apple Mail** and turns them into an order history. It reads order confirmations, **PDF receipts**, shipping and delivery notices, cancellations and refunds, and saves the same kind of files as the LEGO.com scraper.

- **No login, no browser.** It reads the emails already on your Mac. Nothing is sent anywhere.
- **Read-only.** It never changes, moves or marks your emails.
- **Works offline,** and with Mail closed.

It lives in the same Swift package as the LEGO.com app ([README-swift.md](README-swift.md)) and shares its code for the order records and the JSON, CSV and HTML files. Its icon is a blue 2×2 brick; the LEGO.com app's is a red 3×2 brick.

## Get it

Download **LEGO-Mail-Orders-macOS.zip** from the repo's **Releases** page, unzip it, and drag **LEGO Mail Orders.app** to Applications. The first time, macOS can't verify it because it isn't notarized: click **Done**, then **System Settings → Privacy & Security → Open Anyway**.

Or build it yourself:

## Build it (once)

Needs a Mac with Xcode (or the command-line tools: `xcode-select --install`) and macOS 13 or newer.

```bash
cd mac-swift
./build_mail_app.sh
```

This runs the tests, then builds `mac-swift/dist/LEGO Mail Orders.app` (Apple Silicon and Intel) and a zip of it. Drag **the `.app`** to Applications.

To sign it with your own certificate instead of ad-hoc (so Full Disk Access stays on after you rebuild), pass its name: `SIGN_IDENTITY="Apple Development: Jane Doe (AB12CD34EF)" ./build_mail_app.sh`. Run `security find-identity -v -p codesigning` to see the names.

## Give it Full Disk Access (once)

macOS protects Mail's folder (`~/Library/Mail`). Apps can read it only with **Full Disk Access**:

1. Open the app. It shows **Full Disk Access needed**. Click **Open Privacy Settings**.
2. Turn on **LEGO Mail Orders** in the list. If it isn't listed, click **+** and choose it in Applications.
3. Quit the app and open it again.

**After rebuilding the app**, macOS may treat it as a new app. If the warning comes back, remove it from the list with **−**, add it again, and reopen it.

Don't want to grant that? Export the emails instead: in Mail, select your LEGO emails, then **File → Save As…** (or drag them into a Finder folder) to get `.eml` files, or select a mailbox and use **Mailbox → Export Mailbox…** to get an `.mbox`. Then click **Read emails from → Browse…** and choose that folder. Exported files need no special permission.

## Use it

1. Click **Start**.
2. The log shows how many emails were checked and lists each order found.
3. Click **Open HTML report** or **Show files in Finder**.

| Option | What it does |
|---|---|
| **Read emails from** | Apple Mail's folder (default), or a folder of exported `.eml` / `.mbox` files. |
| **Save files to** | Where the files go. Default: `~/Library/Application Support/LEGO Order Scraper/`. |
| **Only orders placed on or after** | Skip older orders (and older emails, which makes it faster). |
| **Also make an HTML report** | Writes `lego_mail_orders.html`. |
| **Leave out tracking numbers** | Tracking numbers are left blank in every file. |
| **Exclude orders with 0 item(s)** | Off by default. When on, orders whose emails gave no items aren't written to the JSON, CSV or HTML (the log lists them). Same as `lego-mail --exclude-empty`. |
| **Save receipt SKUs for Insiders points** | Off by default. When on, each PDF receipt's **Article** number (the "SKU" on the LEGO Insiders Points History) is saved with its set number and name in `lego_sku_lookup.json` in the **Save files to** folder. The LEGO.com app's **Insiders points** mode then uses those instead of searching the web. Answers already there aren't replaced. Same as `lego-mail --save-receipt-skus`. |
| **Start fresh** | Normally, orders found by an earlier run are kept even if their emails have since been deleted. This forgets them. |
| **Receipt PDFs (optional)** | A folder of receipt PDFs saved from Mail (**File → Save Attachments…**), for receipts Mail hasn't downloaded. |
| **Clear log file** | Off by default. When on, the log file is emptied when you click **Start**, so it holds only that run. |
| **Save matched emails for troubleshooting** | Saves every LEGO order email as a text file, with what the app read from it. Each run makes a new folder, `matched-emails-1`, `matched-emails-2`, …, in the **Save files to** folder, or in another folder you choose with **Browse…** under the checkbox. See below. |

Each run reads all the mail again, so there's nothing to resume. A mailbox with tens of thousands of emails takes a few seconds to a minute, because the app looks at each email's sender and subject first and reads only the LEGO ones in full.

## What it saves

| File | Contents |
|---|---|
| `lego_mail_orders.json` | One object per order, with an `items` list. Same format as `lego_orders.json`. |
| `lego_mail_orders.csv` | One row per item. Same columns as `lego_orders.csv`. |
| `lego_mail_orders.html` | The same report as the LEGO.com app's: every order and its items (price of one and line total), a monthly spending table and per-year charts. |
| `~/Library/Logs/LEGO Mail Orders.log` | A record of every run. |

These names differ from the LEGO.com scraper's (`lego_orders.*`), so the two apps never overwrite each other, even in the same folder.

How one order is built from its emails:

- **Items, prices, subtotal, delivery, tax, discounts and total** come from the order confirmation.
- **An order shipped in parts** gets one PDF receipt per shipment. Without an order confirmation, the order's total (and subtotal, tax, …) is all its receipts added up, and its items are every receipt's items. The same receipt read twice (from Mail and from the receipt folder) counts once.
- **A cancelled order's total is $0.00**, as on LEGO.com. Its summary keeps what it would have cost.
- **Status** comes from the latest email: Processing (confirmation only), Shipped, Delivered, Cancelled, Refunded, Returned or Backordered.
- **Item status and tracking number:** a shipping email that lists items updates just those items, so split shipments come out right. One that lists no items updates them all. A cancellation that lists only some items cancels only those items, not the order.
- **Order date:** printed in the email, or else the day the confirmation arrived.
- The same email in two mailboxes (for example Gmail's Inbox and All Mail) is counted once.
- A forwarded copy of a LEGO email is read too.

### PDF receipts

Emails such as "LEGO® Shop Receipt *(receipt number)* from *(date)*" carry the order details in an attached PDF. The app reads the PDF's text with macOS's built-in PDFKit, the same way it reads an email's text, and uses whichever gives the most detail:

- Mail sometimes keeps big attachments outside the email file (for `.partial.emlx` messages, in an `Attachments` folder next to them). The app looks there too.
- An online order's receipt is merged with the order's other emails by its order number (`T…`).
- LEGO's receipt layout is supported: the item table (`Article  Product  Description  Quantity  Unit Price  Discount  Net Price  Net Amount`), where the Product column is the item number and a discount gives the sale price; the date column (`Order Date`, `Invoice No.`, …); and totals without a `$` sign. The part lines of a Minifigure Factory build (starting with `-`) are left out.
- **Only LEGO.com orders are saved:** those with an order number starting with **T** (for example T514535382). Purchases with only a receipt or transaction number, such as LEGO Store receipts, are left out, and the log lists them. Orders like that saved by an earlier version are removed from the files too.
- A scanned PDF (a picture, with no text in it) can't be read. The log counts these as "PDF(s) with no readable text".
- **Mail may not have downloaded the PDF.** For IMAP accounts (Gmail, iCloud and others), Mail often keeps only the email and fetches attachments when you open them. The log counts these as "email(s) whose PDF receipt Mail hasn't downloaded", and the troubleshooting file says so. To fix it, in Mail choose **Settings → Accounts →** *(the account)* **→ Download Attachments: All**, let Mail finish downloading, then run again. Or open each email and click its PDF.
- **Or save the receipts to a folder.** In Mail, select the receipt emails and choose **File → Save Attachments…**, then pick that folder under **Receipt PDFs (optional)** in the app (or `lego-mail --pdf-dir FOLDER`). Every PDF there is read as a receipt. A receipt email whose PDF Mail hadn't downloaded is matched to its saved PDF by the receipt number, which gives it its T order number.

## If orders come out wrong

LEGO doesn't publish the layout of its emails, and it changes from time to time. The app looks for labels such as "Order Number", "Item:", "Qty", "Subtotal" and "Tracking number" anywhere in an email, so it handles many layouts. It can still miss an item or a price in a layout it hasn't seen. To help fix it:

1. Turn on **Save matched emails for troubleshooting** and click **Start**.
2. Click **Show saved email text**. Each file is named `date_order-number_kind_N.txt`. It starts with **What the app read** (items, prices, status), followed by the email's text and the text of any PDF receipt.
3. Send the files for the emails that came out wrong. **They contain your name, address and order details**, so blank those out or share only with someone you trust.

The rules are in `Sources/LegoMail/LegoEmailParser.swift`. Each one has unit tests in `Tests/LegoMailTests/`.

## Command line

The same import without the window. Handy for scripting or testing:

```bash
cd mac-swift
swift run lego-mail --help
swift run lego-mail                                   # read ~/Library/Mail
swift run lego-mail --mail-dir ~/Desktop/lego-emails  # read exported .eml / .mbox files
swift run lego-mail --mail-dir sample-mail --output-dir /tmp/lego-test   # the made-up sample mailbox
swift run lego-mail --read-pdf ~/Downloads/Receipt.pdf  # check one PDF receipt
swift run lego-mail --pdf-dir ~/Desktop/LEGO-receipts     # also read a folder of saved receipt PDFs
```

`--read-pdf` reads a single PDF receipt and prints its text and what the app got from it (number, date, totals, items). It doesn't touch your mail and saves nothing, so it's a quick way to check a receipt before sharing anything.

To read `~/Library/Mail` from Terminal, give **Terminal** Full Disk Access (same steps as above).

## For developers

```
mac-swift/
  Sources/LegoMail/            no UI: reads the mail files and builds the orders
    MailMessage.swift          .emlx / .eml / .mbox files, headers, MIME parts, encodings, PDF attachments
    PDFText.swift              text of a PDF receipt (PDFKit)
    HTMLText.swift             HTML email -> one line per table cell / paragraph
    LegoEmailParser.swift      is it a LEGO order email? order number, kind, items, summary, tracking
    MailOrders.swift           combines an order's emails into one LegoOrder
    MailScanner.swift          walks the mail folder, skips non-LEGO mail by its headers, de-duplicates
    MailRun.swift              one full run: scan, build, write JSON / CSV / HTML
  Sources/LegoMailOrdersApp/   the SwiftUI window
  Sources/lego-mail/           command-line version
  Tests/LegoMailTests/         unit tests + an end-to-end run on sample-mail/
  sample-mail/                 made-up LEGO emails in Mail's formats (make_sample_mail.py writes them)
  build_mail_app.sh            builds dist/LEGO Mail Orders.app
```

- Run the tests: `cd mac-swift && swift test`
- Bump `legoMailVersion` in `Sources/LegoMail/Version.swift` with every change.
- The GitHub Actions workflow **macOS app** also builds this app, checks `lego-mail` against `sample-mail/`, and attaches the zip as **LEGO-Mail-Orders-macOS**.

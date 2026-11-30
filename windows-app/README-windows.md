# LEGO Order Scraper — Windows app

A double-clickable Windows app. It runs the same web UI as the other versions in your default browser, so there's no Python to install. A small console window shows what it's doing.

It's the Python version packaged with [PyInstaller](https://pyinstaller.org/). It uses Chromium through Playwright, like the command line and web UI, and writes the same `lego_orders.json`, `lego_orders.csv` and `lego_orders.html`.

## Get it

There are two versions; pick the one for your PC:

- **x64**: most Windows PCs (Intel or AMD processors).
- **arm64**: Windows on ARM PCs, such as Snapdragon laptops. The x64 version also runs on Windows 11 on ARM through emulation, just more slowly.

To check, open **Settings → System → About** and look at **System type**.

The easiest place to get them is the repo's **Releases** page. They're also built automatically on GitHub's Windows build servers whenever the app's files change:

1. On GitHub, open the repo's **Actions** tab, then the **Windows app** workflow.
2. Click the latest successful run (green check).
3. Under **Artifacts**, download **LEGO-Order-Scraper-windows-x64** or **LEGO-Order-Scraper-windows-arm64**. Each is a zip that contains the app's zip.

To build a new one on demand, click **Run workflow** on that page. Artifacts are kept for 30 days.

## Use it

1. Unzip it anywhere, for example in `Documents`. Keep the whole **LEGO Order Scraper** folder together: the `.exe` needs the `_internal` folder next to it.
2. Double-click **LEGO Order Scraper.exe**.
3. The first time, Windows SmartScreen may say "Windows protected your PC", because the app isn't code-signed. Click **More info**, then **Run anyway**.
4. A console window opens and the web page opens in your default browser.
5. Click **Start**. The first run downloads the browser the scraper uses (about 150 MB, once).
6. A Chromium window opens. Log in to LEGO.com there, then click **"I've logged in, continue"** on the web page. Your login is saved for next time.
7. Results appear as download links on the page.

To save the files somewhere else, use **Save files to → Browse…** at the top of the page. It opens the normal Windows folder dialog, and the page remembers your choice.

Other options on the page: **Leave out tracking numbers**, **Fresh** (refetch everything), **Headless** (no browser window, once you're logged in), and **Clear log file** (empties the log when you click **Start**, so it holds only that run; the page remembers it).

**What to fetch: LEGO Insiders points** reads your LEGO Insiders Points History instead of your orders: every purchase that earned points, online and in LEGO Stores, with the points each item earned. It saves `lego_insiders_purchases.json`, `.csv` and `.html`, and finds the set number and name of SKU-only lines on Brickset (**Look up SKUs on Brickset**, kept in `lego_sku_lookup.json`; **Use LEGO SKU lookup file** uses the answers already there). Details: [LEGO Insiders points](../README.md#lego-insiders-points).

The Apple Mail reader is Mac-only.

**To quit:** click **Quit app** on the page, or close the console window. Progress is saved after every order, so quitting mid-run loses nothing already fetched.

| What | Where |
|---|---|
| Your orders (JSON, CSV, HTML), saved login, downloaded browser | `%LOCALAPPDATA%\LEGO Order Scraper\` (orders: or the folder chosen under **Save files to**) |
| Log | `%LOCALAPPDATA%\LEGO Order Scraper\LEGO Order Scraper.log` |

To open that folder, paste `%LOCALAPPDATA%\LEGO Order Scraper` into File Explorer's address bar. Delete the folder to reset everything.

## Giving it to someone else

Share the zip. It contains none of your data or login: those stay in your own `%LOCALAPPDATA%` folder. The other person needs Windows 10 or 11 (64-bit), and logs in with their own LEGO account.

## For developers

- **Build on a Windows PC** (Python 3.10+ from python.org), in PowerShell:
  ```powershell
  cd windows-app
  powershell -ExecutionPolicy Bypass -File build_windows.ps1
  ```
  The result is `windows-app\dist\LEGO-Order-Scraper-windows-x64.zip` or `-arm64.zip`, matching the PC's CPU (and the Python installed). It can't be built on a Mac: PyInstaller only builds for the system it runs on.
- The scripts in this folder are copies. The repo root is the source of truth, and `lego_orders_app.py` comes from `mac-app/`. Run `./sync_copies.sh` after editing; a test fails if a copy is out of date.
- Debug options:
  - `"LEGO Order Scraper.exe" --serve-only` runs just the server.
  - `--run-scraper --help` shows the scraper's own options.
  - `--self-test` downloads Chromium if needed, opens a page with it, and prints `SELF-TEST OK`.
- The GitHub Actions workflow (`.github/workflows/windows-app.yml`) builds the app twice, x64 and arm64, each on a matching Windows machine. It then checks each one: the tests, the CPU type of its `.exe` files (`check_exe_arch.py`), `--version`, `--self-test`, and the web server answering. Only then does it attach the zip.

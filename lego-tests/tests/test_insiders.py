"""--insiders: reading the LEGO Insiders Points History (the same logic and files as the Mac app's
Insiders points mode). Parsing, the JSON/CSV/HTML files, paging and when to stop, the SKU lookup
file, and SKU lookups through DuckDuckGo and Google -- all against a fake browser page."""
import os as _os
SRC = _os.environ.get("LEGO_SRC") or _os.path.dirname(_os.path.dirname(_os.path.dirname(_os.path.abspath(__file__))))
import contextlib, io, json, sys, tempfile, datetime, urllib.parse
from pathlib import Path
import os as _os2, tempfile as _tf
_sandbox = _tf.mkdtemp(prefix="lego_sandbox_")
_os2.environ["LEGO_WORK_DIR"] = _os2.path.join(_sandbox, "data")
_os2.environ["LEGO_LOG_FILE"] = _os2.path.join(_sandbox, "test.log")
sys.path.insert(0, SRC)
import lego_orders_scraper as s


def insiders_page(rows):
    return ("My Membership\nPoints History\nPoints are only applied to your point balance once the order has been shipped.\n"
            "Points Earned\nPurchases Made\nRewards Redeemed\nPurchase Date\tPurchase\tPoints Earned\n"
            + "\n".join(rows) + "\n1\n2\n3\nCommunication Language Preference:\nEnglish\n")


ROW_ONLINE = """11/27/2026\tWEB_T100000101\t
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
ROW_STORE = """11/15/2026\tLBR_20261115_0001_1_LEGO0000000001\t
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


def row(n, date):
    return f"{date}\tWEB_T10000000{n}\t\nInvoice: WEB_555000000{n}\n+{n}00\nItem 7500{n} Set {n}\n+{n}00\n"


# ---- parsing ----
ps = s.parse_insiders_purchases(insiders_page([ROW_ONLINE, ROW_STORE]))
assert [p.purchase_id for p in ps] == ["WEB_T100000101", "LBR_20261115_0001_1_LEGO0000000001"]
web, store = ps
assert web.simple_date == datetime.date(2026, 11, 27) and web.channel == "Online" and web.order_number == "T100000101"
assert [i.number for i in web.invoices] == ["WEB_5550000101", "WEB_5550000102"] and web.points == 1207
items = web.invoices[0].items
assert [i.sku for i in items] == ["6000001", None, "6000002", "6000003"]
assert [i.item_number for i in items] == [None, "75444", None, None]
assert [i.name for i in items] == [None, "AT-RT Attack", "SPECIAL BOX, NO. 43", "MINI HEAD NO. 1965"]
assert [i.points for i in items] == [182, 234, 0, 0]
assert store.channel == "LEGO Store" and store.order_number is None and store.points == 1747 and len(store.items) == 4
assert store.items[2].name == "Star Trek: U.S.S. Enterprise NCC-1701 Bridge" and store.items[2].item_number == "11385"
assert s.parse_insiders_purchases(insiders_page([])) == [] and s.parse_insiders_purchases("") == []
print("Points History parsing (purchases, invoices, items, SKUs, points): OK")

# ---- files ----
tmp = Path(tempfile.mkdtemp(prefix="lego_insiders_"))
s.write_insiders_outputs(ps, tmp / "p.json", tmp / "p.csv", tmp / "p.html")
again = s.load_insiders_purchases(tmp / "p.json")
assert [p.to_dict() for p in again] == [p.to_dict() for p in ps]
rows = [r for r in open(tmp / "p.csv", encoding="utf-8", newline="").read().split("\r\n") if r]
assert rows[0] == ",".join(s.INSIDERS_CSV_HEADER) and len(rows) == 1 + 5 + 4
assert rows[2].startswith("11/27/2026,WEB_T100000101,Online,T100000101,1207,WEB_5550000101,1142,75444,,AT-RT Attack,234")
page_html = (tmp / "p.html").read_text(encoding="utf-8")
assert '<div class="n">2,954</div><div class="l">Points earned</div>' in page_html
assert 'id="p-WEB_T100000101"' in page_html and "/member/orders/details/T100000101" in page_html
assert '<h1 id="top">' in page_html and 'href="#top"' in page_html
old = s.InsidersPurchase("WEB_T100000001", "01/05/2025", [s.InsidersInvoice("X", 10)])
changed = s.InsidersPurchase(store.purchase_id, store.date, [])
merged = s.merge_insiders_purchases([web], [old, changed, web])
assert [p.purchase_id for p in merged] == ["WEB_T100000101", "LBR_20261115_0001_1_LEGO0000000001", "WEB_T100000001"]
print("JSON / CSV / HTML files and merging: OK")


# ---- a fake browser page ----
class FakePage:
    def __init__(self, pages):
        self.pages, self.current, self.url, self.clicked = pages, 0, "", []
        self.google, self.duck, self.blocked_google, self.typed, self.google_visits = {}, {}, False, [], []

    def wait_for_timeout(self, ms):
        pass

    def query(self):
        q = urllib.parse.parse_qs(urllib.parse.urlsplit(self.url).query).get("q")
        return q[0] if q else None


def fake_goto(page, url, timeout=30000):
    if "google." in url:
        page.google_visits.append(url)
        page.url = "https://www.google.com/sorry/index" if page.blocked_google else url
    else:
        page.url = url
        if "insiders" in url:
            page.current = 0
    return True


def fake_text(page):
    if "duckduckgo." in page.url or "google." in page.url:
        return "results"
    return page.pages[page.current]


def fake_click(page, n):
    if n > len(page.pages):
        return False
    page.clicked.append(n)
    page.current = n - 1
    return True


def fake_hrefs(page):
    q = page.query()
    if not q:
        return []
    table = page.duck if "duckduckgo." in page.url else page.google
    for key, links in table.items():
        if key in q:
            if "duckduckgo." in page.url:
                return ["https://duckduckgo.com/l/?uddg=" + urllib.parse.quote(l, safe="") for l in links]
            return links
    return []


def fake_submit(page, query):
    if "google." not in page.url:
        return False
    page.typed.append(query)
    page.url = ("https://www.google.com/sorry/index" if page.blocked_google
                else "https://www.google.com/search?" + urllib.parse.urlencode({"q": query}))
    return True


s._goto, s._page_main_text, s._click_page_number = fake_goto, fake_text, fake_click
s._link_hrefs, s._submit_search, s._page_html = fake_hrefs, fake_submit, (lambda page: "")
s._click_label = lambda page, label: False


def run(page, folder, **kw):
    fake_goto(page, s.INSIDERS_PURCHASES_URL)  # scrape_insiders() opens the page before run_insiders()
    out = io.StringIO()
    with contextlib.redirect_stdout(out):
        result = s.run_insiders(page, folder / s.INSIDERS_JSON_NAME, folder / s.INSIDERS_CSV_NAME,
                                folder / s.INSIDERS_HTML_NAME, delay=0, page_wait=1, **kw)
    return result, out.getvalue()


# ---- paging and when to stop ----
d = Path(tempfile.mkdtemp(prefix="lego_insiders_"))
page = FakePage([insiders_page([row(5, "11/05/2026"), row(4, "10/04/2026")]),
                 insiders_page([row(3, "09/03/2026"), row(2, "08/02/2026")]),
                 insiders_page([row(1, "07/01/2026")])])
everything, log = run(page, d, look_up=False)
assert [p.order_number for p in everything] == ["T100000005", "T100000004", "T100000003", "T100000002", "T100000001"]
assert page.clicked == [2, 3] and "(that was the last page)" in log and (d / s.INSIDERS_HTML_NAME).is_file()
page.pages[0] = insiders_page([row(6, "11/20/2026"), row(5, "11/05/2026")])
page.pages[1] = insiders_page([row(4, "10/04/2026"), row(3, "09/03/2026")])
page.clicked = []
again, _ = run(page, d, look_up=False)
assert len(again) == 6 and again[0].order_number == "T100000006" and page.clicked == [2]
print("Reads every page, then later runs stop at a page of saved purchases: OK")

d = Path(tempfile.mkdtemp(prefix="lego_insiders_"))
page = FakePage([insiders_page([row(5, "11/05/2026"), row(4, "10/04/2026")]),
                 insiders_page([row(3, "09/03/2026"), row(2, "08/02/2026")]),
                 insiders_page([row(1, "07/01/2026")])])
run(page, d, look_up=False, since_date=datetime.date(2026, 9, 1))
assert page.clicked == [2]
page.clicked = []
all5, _ = run(page, d, look_up=False, since_date=datetime.date(2010, 1, 1))
assert len(all5) == 5 and page.clicked == [2, 3]
page.clicked = []
run(page, d, look_up=False, since_date=datetime.date(2010, 1, 1))
assert page.clicked == []
print("Keeps going past saved pages when earlier runs stopped at a later date: OK")

d = Path(tempfile.mkdtemp(prefix="lego_insiders_"))
pages2 = [insiders_page([row(5, "11/05/2026"), row(4, "10/04/2026")]), insiders_page([row(3, "09/03/2026"), row(2, "08/02/2026")])]
since, _ = run(FakePage(pages2), d, look_up=False, since_date=datetime.date(2026, 9, 1))
assert [p.order_number for p in since] == ["T100000005", "T100000004", "T100000003"]
most, _ = run(FakePage(pages2), d, look_up=False, fresh=True, max_purchases=3)
assert len(most) == 3
print("Since date and maximum: OK")


# ---- Brickset pages, links, the lookup file ----
def brickset_page(number, name, item_numbers):
    return (f'<html><head><title>LEGO {number} | Brickset</title></head><body><section class="featurebox"><dl>\n'
            f"<dt>Number</dt>\n<dd>{number}</dd>\n<dt>Name</dt>\n<dd>{name}</dd>\n"
            '<dt>Theme</dt>\n<dd><a href="/sets/theme-Promotional">Promotional</a></dd>\n'
            f"<dt>LEGO item numbers</dt>\n<dd>{item_numbers}</dd>\n</dl></section></body></html>")


bp = brickset_page("40914-1", "Retro Jukebox", "NA: 6590870<br/>EU: 6590869")
assert s.parse_brickset_set_page(bp, "6590870", "u1") == {"item_number": "40914", "name": "Retro Jukebox", "url": "u1"}
assert s.parse_brickset_set_page(bp, "6590869", "u") and not s.parse_brickset_set_page(bp, "659087", "u")
assert not s.parse_brickset_set_page(bp, "6000001", "u")
no_field = ("<dl><dt>Number</dt><dd>40775-1</dd><dt>Name</dt><dd>Mini Knight&#39;s Castle</dd>"
            "<dt>Notes</dt><dd>Gift with purchase, LEGO item 6000020.</dd></dl>")
assert s.parse_brickset_set_page(no_field, "6000020", "u") == {"item_number": "40775", "name": "Mini Knight's Castle", "url": "u"}
assert s._decode_html_entities("Vader&#39;s &#x2019;x&rsquo; &lt;b&gt;") == "Vader's ’x&rsquo; <b>"
assert s.brickset_set_links([
    "https://www.google.com/preferences", "https://brickset.com/sets/40914-1/Retro-Jukebox",
    "https://www.google.com/url?q=https://brickset.com/sets/40914-1/Retro-Jukebox&sa=U",
    "https://www.google.com/url?esrc=s&q=&rct=j&sa=U&url=https://brickset.com/sets/75427-1/SMART-Play&ved=x",
    "https://brickset.com/sets/theme-Promotional", "https://brickset.com/minifigs/sw0001",
]) == ["https://brickset.com/sets/40914-1/Retro-Jukebox", "https://brickset.com/sets/75427-1/SMART-Play"]
assert s.google_web_search_url("6590870 site:brickset.com") == "https://www.google.com/search?q=6590870%20site:brickset.com&udm=14&hl=en"
cache_file = tmp / s.SKU_LOOKUP_NAME
s.save_sku_cache({"6590870": {"item_number": "40914", "name": "Retro Jukebox", "url": ""}, "6000009": None}, cache_file)
saved = json.loads(cache_file.read_text(encoding="utf-8"))
assert list(saved) == ["__version", "6000009", "6590870"] and saved["__version"] == s.SKU_LOOKUP_VERSION
assert s.load_sku_cache(cache_file) == {"6590870": {"item_number": "40914", "name": "Retro Jukebox", "url": ""}, "6000009": None}
cache_file.write_text('{"6000009": null, "6590870": {"item_number": "40914", "name": "Retro Jukebox", "url": ""}}', encoding="utf-8")
assert "6000009" not in s.load_sku_cache(cache_file)  # an older version's "not found" is retried
print("Brickset pages, search-result links, the lookup file: OK")

# ---- SKU lookups ----
fetched = []
def fetch(url):
    fetched.append(url)
    if "40775" in url:
        return "<dl><dt>Number</dt><dd>40775-1</dd><dt>Name</dt><dd>Mini Knight&#39;s Castle</dd><dt>Notes</dt><dd>Item 6000012</dd></dl>"
    if "40914" in url:
        return brickset_page("40914-1", "Retro Jukebox", "NA: 6590870<br/>EU: 6590869")
    return brickset_page("99999-1", "Other Set", "NA: 6111111")

sku_row = "11/21/2026\tWEB_T100000301\t\nInvoice: WEB_5550000301\n+5720\nSKU: 6590870\n+0\nSKU: 6000009\n+0\nSKU: 6000012\n+0\nItem 75427 SMART Play: Throne Room Duel & A-Wing\n+4160\n"
d = Path(tempfile.mkdtemp(prefix="lego_insiders_"))
page = FakePage([insiders_page([sku_row])])
page.google = {"6590870": ["https://www.google.com/url?q=https://brickset.com/sets/40914-1/Retro-Jukebox&sa=U"],
               "6000009": ["https://brickset.com/sets/99999-1/Other-Set"]}
page.duck = {"6000012": ["https://brickset.com/sets/40775-1/Mini-Knights-Castle"]}
result, log = run(page, d, look_up=True, lookup_delay=0, fetch_html=fetch)
its = result[0].items
assert [i.item_number for i in its] == ["40914", None, "40775", "75427"], [i.item_number for i in its]
assert [i.name for i in its] == ["Retro Jukebox", None, "Mini Knight's Castle", "SMART Play: Throne Room Duel & A-Wing"]
assert fetched == ["https://brickset.com/sets/40914-1/Retro-Jukebox", "https://brickset.com/sets/99999-1/Other-Set",
                   "https://brickset.com/sets/40775-1/Mini-Knights-Castle"], fetched
assert len([v for v in page.google_visits if "udm=14" in v]) == 2 and page.typed == ["6000009 site:brickset.com -ai"]
assert ",40914,6590870,Retro Jukebox,0,https://brickset.com/sets/40914-1/Retro-Jukebox" in (d / s.INSIDERS_CSV_NAME).read_text(encoding="utf-8")
print("SKU lookups: DuckDuckGo, then Google's Web tab, then Google with -ai: OK")

fetched.clear()
run(page, d, look_up=True, lookup_delay=0, fetch_html=fetch)
assert fetched == []  # every SKU was asked already
page.blocked_google = True
_, log = run(page, d, look_up=True, lookup_delay=0, fetch_html=fetch, fresh=True)
assert "Google Web (6000009 site:brickset.com): asked for its robot check" in log and "-ai)" not in log and fetched == []
print("Each SKU looked up once; Google not asked again after its robot check: OK")

# ---- "Use LEGO SKU lookup file" ----
d = Path(tempfile.mkdtemp(prefix="lego_insiders_"))
two = "11/21/2026\tWEB_T100000302\t\nInvoice: WEB_5550000302\n+100\nSKU: 6590870\n+0\nSKU: 6000021\n+0\n"
s.save_sku_cache({"6590870": {"item_number": "40914", "name": "Retro Jukebox", "url": ""},
                  "6000021": {"item_number": "40001", "name": "Test Set", "url": ""}}, d / s.SKU_LOOKUP_NAME)
page = FakePage([insiders_page([two])])
r, _ = run(page, d, look_up=False)
assert [i.item_number for i in r[0].items] == ["40914", "40001"] and page.google_visits == []
assert r[0].items[0].brickset_url is None  # receipt answers have no page
r, log = run(page, d, look_up=True, use_sku_file=False, fresh=True, lookup_delay=0, fetch_html=lambda u: "")
assert [i.item_number for i in r[0].items] == [None, None] and len([v for v in page.google_visits if "udm=14" in v]) == 2
kept = s.load_sku_cache(d / s.SKU_LOOKUP_NAME)
assert kept["6590870"]["item_number"] == "40914" and kept["6000021"]["item_number"] == "40001"
print("Use the SKU lookup file, or ignore it (without losing its answers): OK")

print("\nALL INSIDERS TESTS PASSED")

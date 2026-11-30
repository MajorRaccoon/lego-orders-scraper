"""The page's "Clear log file" option: when the Mac/Windows app installed its hook, starting a scrape
with clear_log empties the log first; without the option (or without a hook) the log is left alone."""
import os as _os
SRC = _os.environ.get("LEGO_SRC") or _os.path.dirname(_os.path.dirname(_os.path.dirname(_os.path.abspath(__file__))))
import contextlib, io, sys, time
from pathlib import Path
import os as _os2, tempfile as _tf
_sandbox = _tf.mkdtemp(prefix="lego_sandbox_")
_os2.environ["LEGO_WORK_DIR"] = _os2.path.join(_sandbox, "data")
_os2.environ["LEGO_LOG_FILE"] = _os2.path.join(_sandbox, "test.log")
sys.path.insert(0, SRC)
import lego_orders_webapp as webapp

webapp.SCRAPER_PATH = Path(__file__).resolve().parent / "fake_scraper.py"
log_path = Path(_sandbox) / "app.log"
log = open(log_path, "a", buffering=1, encoding="utf-8")
log.write("old run line\n")

cleared = []
def clear_log():
    log.flush()
    log.truncate(0)
    cleared.append(True)

def run(config):
    job = webapp.ScrapeJob()
    with contextlib.redirect_stdout(io.StringIO()):
        job.start(config)
        for _ in range(100):
            if job.snapshot()["status"] != "running":
                break
            try:
                job.send_enter("")
            except RuntimeError:
                pass
            time.sleep(0.1)

# No hook (Docker, or started by hand): nothing offered, nothing cleared.
assert webapp.app.test_client().get("/config").get_json()["can_clear_log"] is False
run({"clear_log": True})
assert log_path.read_text(encoding="utf-8") == "old run line\n"
print("Without the app's hook the option isn't offered and the log is kept: OK")

webapp.CLEAR_LOG_HOOK = clear_log
assert webapp.app.test_client().get("/config").get_json()["can_clear_log"] is True
run({"clear_log": False})
assert not cleared and "old run line" in log_path.read_text(encoding="utf-8")
print("Option off: the log is kept: OK")

run({"clear_log": True})
assert cleared == [True]
log.write("new run line\n")
assert log_path.read_text(encoding="utf-8") == "new run line\n", repr(log_path.read_text(encoding="utf-8"))
print("Option on: the log is emptied when the scrape starts, and new lines go to the start: OK")

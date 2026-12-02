"""Local preview server for Book Club, on http://localhost:8123.
Like Vercel (vercel.json): a club lives at /<address> (served by club.html), and old /c/<address>
links forward there. If js/config.local.js exists, it is served in place of js/config.js, so the site
talks to the local test database (`npx supabase start`) instead of the real one. config.local.js is
gitignored and never uploaded.
Run: python scripts/dev_server.py"""
import http.server, re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CLUB = re.compile(r"/([A-Za-z0-9][A-Za-z0-9-]{1,38}[A-Za-z0-9])/?")


class Handler(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *a, **k):
        super().__init__(*a, directory=str(ROOT), **k)

    def do_GET(self):
        p, _, q = self.path.partition("?")
        m = re.fullmatch(r"/c/([^/]+)/?", p)
        if m:  # old address: forward, keeping ?join= / ?reset=
            self.send_response(308)
            self.send_header("Location", f"/{m.group(1)}" + (f"?{q}" if q else ""))
            self.end_headers()
            return
        super().do_GET()

    def translate_path(self, path):
        p = path.split("?", 1)[0].split("#", 1)[0]
        if CLUB.fullmatch(p) and not (ROOT / p.strip("/")).exists():
            path = "/club.html"
        elif p == "/js/config.js" and (ROOT / "js" / "config.local.js").exists():
            path = "/js/config.local.js"
        return super().translate_path(path)

    def end_headers(self):
        self.send_header("Cache-Control", "no-store")
        super().end_headers()


if __name__ == "__main__":
    http.server.ThreadingHTTPServer(("127.0.0.1", 8123), Handler).serve_forever()

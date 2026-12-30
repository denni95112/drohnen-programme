#!/usr/bin/env python3
"""Stands in for GitHub: github.py <port> <folder> [token] [expired]. The folder holds <repository>/<version>/<files>."""
import http.server, json, pathlib, sys

PORT, ROOT = int(sys.argv[1]), pathlib.Path(sys.argv[2])
TOKEN = sys.argv[3] if len(sys.argv) > 3 else ""
EXPIRED = len(sys.argv) > 4  # every key is refused, also for what is public


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *args): pass

    def answer(self, status, body=b"", kind="application/json; charset=utf-8", **headers):
        self.send_response(status)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        for name, value in headers.items(): self.send_header(name, value)
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        parts = self.path.split("?")[0].strip("/").split("/")
        base = f"http://127.0.0.1:{PORT}"
        # As GitHub does it: the file itself lies elsewhere, and there the key would be an error
        if parts[0] == "datei":
            if self.headers.get("Authorization"): return self.answer(400, b"{}")
            return self.answer(200, (ROOT / "/".join(parts[1:])).read_bytes(), "application/octet-stream")
        if EXPIRED and self.headers.get("Authorization"): return self.answer(401, b"{}")
        if TOKEN and self.headers.get("Authorization") != f"Bearer {TOKEN}": return self.answer(404, b"{}")
        if len(parts) == 4 and parts[0] == "repos" and parts[3] == "releases" and (ROOT / parts[2]).is_dir():
            releases = [{"tag_name": version.name, "draft": version.name.endswith("9"), "prerelease": "-" in version.name, "body": "## Neu\n- „Größer“ & 'besser'\n$(touch /tmp/boese)", "html_url": f"https://github.com/denni95112/{parts[2]}/releases/tag/{version.name}",
                         "assets": [{"name": file.name, "url": f"{base}/repos/{parts[1]}/{parts[2]}/releases/assets/{version.name}/{file.name}"} for file in sorted(version.iterdir())]} for version in sorted((ROOT / parts[2]).iterdir())]
            return self.answer(200, json.dumps(releases).encode())
        if len(parts) == 7 and parts[4] == "assets":
            assert self.headers["Accept"] == "application/octet-stream"
            return self.answer(302, Location=f"http://localhost:{PORT}/datei/{parts[2]}/{parts[5]}/{parts[6]}")
        self.answer(404, b"{}")


http.server.ThreadingHTTPServer(("0.0.0.0", PORT), Handler).serve_forever()

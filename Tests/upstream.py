"""Stands in for every service on a one-time Mac: port 443, HTTPS. With "-" for the certificate, a port and perhaps
the key it wants, it is a program with a local model. The key decides the answer; each request is
written down with the key it carried, so the test sees which key reached which address."""
import http.server, ssl, sys

class Service(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def answer(self):
        self.rfile.read(int(self.headers.get("Content-Length") or 0))
        key = next((self.headers[h] for h in ("X-Api-Key", "Authorization", "X-Subscription-Token") if self.headers[h]), "none")
        with open(sys.argv[2], "a") as seen:
            seen.write(f"{self.headers['Host']} {self.path} {key.removeprefix('Bearer ')}\n")
        code = 401 if len(sys.argv) > 4 and sys.argv[4] not in key else 401 if "bad" in key else 503 if "down" in key else 302 if "moved" in key else 200
        self.send_response(code)
        self.send_header("Content-Length", "2")
        if code == 302:
            self.send_header("Location", "https://elsewhere.test/")
        self.end_headers()
        self.wfile.write(b"ok")
    do_GET = do_POST = answer
    def log_message(self, *_): pass

local = sys.argv[1] == "-"
server = http.server.ThreadingHTTPServer(("127.0.0.1", int(sys.argv[3]) if local else 443), Service)
if not local:
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.load_cert_chain(sys.argv[1])
    server.socket = context.wrap_socket(server.socket, server_side=True)
server.serve_forever()

from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

class Site(BaseHTTPRequestHandler):
    def do_GET(self):
        pages = {"/": "Office intranet", "/lab-admin": "Fictional admin page",
                 "/help/lab-admin-guide": "Office help guide"}
        if self.path not in pages:
            self.send_error(404)
            return
        body = (pages[self.path] + "\n").encode()
        self.send_response(200)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

ThreadingHTTPServer(("10.10.20.10", 80), Site).serve_forever()


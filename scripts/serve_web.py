#!/usr/bin/env python3
"""Serve the opview web build from the comma device and proxy /stream to webrtcd.

Browsers block a page from calling webrtcd on another origin, so the page and
/stream must share one origin. Standard library only: works with any python3.

Usage (on the device):  python3 serve_web.py [web_dir] [--port 5050]
Then open http://<device-ip>:5050 in Safari → Share → Add to Home Screen.
"""

import argparse
import functools
import os
import urllib.error
import urllib.request
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer

WEBRTCD = "http://127.0.0.1:5001/stream"


class Handler(SimpleHTTPRequestHandler):
  def end_headers(self):
    # check for a new build on every launch (an unchanged file is a quick 304): without this,
    # Safari keeps an old main.dart.js for hours after a deploy
    self.send_header("Cache-Control", "no-cache")
    super().end_headers()

  def do_POST(self):
    if self.path != "/stream":
      self.send_error(404)
      return
    body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
    req = urllib.request.Request(WEBRTCD, data=body, headers={"Content-Type": "application/json"})
    try:
      with urllib.request.urlopen(req, timeout=10) as resp:
        status, payload = resp.status, resp.read()
    except urllib.error.HTTPError as e:
      status, payload = e.code, e.read()
    except OSError as e:  # webrtcd not running (offroad, or OpviewEnabled off)
      status, payload = 502, f"webrtcd unreachable: {e}".encode()
    if status != 200:  # the app's status line truncates errors; keep the full one in the log
      print(f"/stream {status}: {payload.decode(errors='replace')}", flush=True)
    self.send_response(status)
    self.send_header("Content-Type", "application/json")
    self.send_header("Content-Length", str(len(payload)))
    self.end_headers()
    self.wfile.write(payload)


def main():
  parser = argparse.ArgumentParser()
  parser.add_argument("root", nargs="?", default=os.path.join(os.path.dirname(os.path.abspath(__file__)), "web"))
  parser.add_argument("--port", type=int, default=5050)
  args = parser.parse_args()

  server = ThreadingHTTPServer(("0.0.0.0", args.port), functools.partial(Handler, directory=args.root))
  print(f"serving {args.root} on http://0.0.0.0:{args.port}", flush=True)
  server.serve_forever()


if __name__ == "__main__":
  main()

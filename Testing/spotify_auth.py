#!/usr/bin/env python3
"""One-time Spotify auth for Ridecast — grabs a refresh token with the
user-read-currently-playing scope. Stdlib only. Writes token to /tmp."""
import base64
import json
import urllib.parse
import urllib.request
import webbrowser
from http.server import BaseHTTPRequestHandler, HTTPServer

CLIENT_ID = "f6e7d3502bee4232a9cc0b2945ccbc18"
CLIENT_SECRET = "a4be5cfad2ff44818d6cc8101eb5074b"
REDIRECT_URI = "http://127.0.0.1:8888/callback"
SCOPE = "user-read-currently-playing"
TOKEN_OUT = "/tmp/ridecast-spotify-token.txt"

auth_url = "https://accounts.spotify.com/authorize?" + urllib.parse.urlencode({
    "client_id": CLIENT_ID,
    "response_type": "code",
    "redirect_uri": REDIRECT_URI,
    "scope": SCOPE,
})


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        params = urllib.parse.parse_qs(urllib.parse.urlparse(self.path).query)
        if "code" not in params:
            self.send_response(400); self.end_headers()
            self.wfile.write(b"No code. Check the redirect URI on the dashboard.")
            return
        code = params["code"][0]
        # Exchange code -> tokens
        basic = base64.b64encode(f"{CLIENT_ID}:{CLIENT_SECRET}".encode()).decode()
        body = urllib.parse.urlencode({
            "grant_type": "authorization_code",
            "code": code,
            "redirect_uri": REDIRECT_URI,
        }).encode()
        req = urllib.request.Request(
            "https://accounts.spotify.com/api/token",
            data=body,
            headers={"Authorization": f"Basic {basic}",
                     "Content-Type": "application/x-www-form-urlencoded"},
        )
        try:
            resp = json.load(urllib.request.urlopen(req))
            refresh = resp["refresh_token"]
            with open(TOKEN_OUT, "w") as f:
                f.write(refresh)
            self.send_response(200); self.send_header("Content-Type", "text/html"); self.end_headers()
            self.wfile.write(b"<h2>Ridecast connected. You can close this tab.</h2>")
            print("REFRESH_TOKEN_SAVED")
        except Exception as e:
            self.send_response(500); self.end_headers()
            self.wfile.write(f"Token exchange failed: {e}".encode())
            print(f"ERROR: {e}")

    def log_message(self, *a):
        pass


print("Open this URL to authorize:\n")
print(auth_url + "\n")
try:
    webbrowser.open(auth_url)
except Exception:
    pass
print("Waiting for callback on 127.0.0.1:8888 ...")
HTTPServer(("127.0.0.1", 8888), Handler).handle_request()
print("Done.")

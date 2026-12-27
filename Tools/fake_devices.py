#!/usr/bin/env python3
"""Pretend Denon, Audioflow and WiiM, for trying the app in the simulator without touching real equipment.

Ports: Denon 9023, Audioflow 9080, WiiM 9443 (HTTPS), WiiM queue 9444, YouTube 9445, and every command received at http://127.0.0.1:9099/log
To run several at once, give each a different PORT_SHIFT, which is added to every port, including the log's.
Usage: fake_devices.py [address to listen on, default 127.0.0.1]
"""
import html, json, os, re, socketserver, ssl, subprocess, sys, tempfile, threading, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HOST = sys.argv[1] if len(sys.argv) > 1 else "127.0.0.1"
SHIFT = int(os.environ.get("PORT_SHIFT", 0))
LOG = []
tv = {"on": False, "vol": 48, "mute": False, "src": "TV"}
amp = {"on": False, "vol": 40, "mute": False, "src": "SAT/CBL"}
zones = [["Living room", 1], ["Alfresco", 0], ["Garage", 0], ["Rumpus", 0]]
TRACKS = ["First Song", "Second Song", "Third Song"]
music = {"status": "pause", "track": 0, "loop": "4", "pos": 30.0, "at": time.time()}


def position():
    """Seconds into the pretend song, which is 200 seconds long and moves only while playing."""
    now = time.time()
    if music["status"] == "play": music["pos"] = min(music["pos"] + now - music["at"], 200)
    music["at"] = now
    return music["pos"]


NAMES = {"BD": "Blu-ray", "TV": "TV Audio", "SAT/CBL": "CBL/SAT", "GAME": "Game", "AUX1": "AUX", "CD": "CD"}


class Denon(socketserver.StreamRequestHandler):
    def handle(self):
        pending = b""
        while data := self.request.recv(1024):
            pending += data
            while b"\r" in pending:
                line, pending = pending.split(b"\r", 1)
                self.request.sendall("".join(x + "\r" for x in self.reply(line.decode())).encode())

    def reply(self, c):
        if not c.endswith("?"):
            LOG.append("denon " + c)
        if c == "Z2?":
            return ["Z2ON" if amp["on"] else "Z2OFF", "Z2" + amp["src"], f"Z2{amp['vol']:02d}", "SVOFF"]
        if c == "Z2MU?":
            return ["Z2MUON" if amp["mute"] else "Z2MUOFF"]
        if c == "SSFUN ?":
            return [f"SSFUN{k} {v}   " for k, v in NAMES.items()] + ["SSFUN END"]
        if c == "SSSOD ?":
            return [f"SSSOD{k} {'DEL' if k == 'CD' else 'USE'}" for k in NAMES] + ["SSSODNET USE", "SSSOD END"]
        if c == "ZM?": return ["ZMON" if tv["on"] else "ZMOFF"]
        if c == "SI?": return ["SI" + tv["src"]]
        if c == "MV?": return [f"MV{tv['vol']:02d}", "MVMAX 80"]
        if c == "MU?": return ["MUON" if tv["mute"] else "MUOFF"]
        v = c[2:]
        if c[:2] != "Z2":
            if c[:2] == "ZM": tv["on"] = v == "ON"
            elif c[:2] == "SI": tv["src"] = v
            elif c[:2] == "MV": tv["vol"] = int(v)
            elif c[:2] == "MU": tv["mute"] = v == "ON"
            return [c]
        if v in ("ON", "OFF"): amp["on"] = v == "ON"
        elif v in ("MUON", "MUOFF"): amp["mute"] = v == "MUON"
        elif v.isdigit(): amp["vol"] = int(v)
        else: amp["src"] = v
        return [c]


class Web(BaseHTTPRequestHandler):
    def log_message(self, *a): pass

    def send(self, body, code=200):
        body = (body if isinstance(body, str) else json.dumps(body)).encode()
        self.send_response(code)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)


class Audioflow(Web):
    def listing(self):
        self.send({"zones": [{"id": i, "name": n, "enabled": 1, "state": "on" if s else "off"} for i, (n, s) in enumerate(zones)]})

    def do_GET(self):
        if self.path == "/switch": self.send({"name": "Audioflow", "model": "3S-4Z"})
        elif self.path == "/zones": self.listing()
        else: self.send("no", 404)

    def do_PUT(self):
        body = self.rfile.read(int(self.headers["Content-Length"])).decode()
        LOG.append(f"audioflow {self.path} {body}")
        if self.path == "/zones":
            for z, s in zip(zones, body.split()): z[1] = int(s)
        else: zones[int(self.path.rsplit("/", 1)[1]) - 1][1] = int(body)
        self.listing()


class WiiM(Web):
    def do_GET(self):
        c = self.path.split("command=", 1)[-1]
        if c == "getStatusEx": return self.send({"project": "WiiM_Pro_Plus"})
        if c == "getPlayerStatus": return self.send({"status": music["status"], "loop": music["loop"], "curpos": str(int(position() * 1000)), "totlen": "200000", "Title": "", "Artist": "", "Album": ""})
        if c == "getMetaInfo": return self.send({"metaData": {"title": TRACKS[music["track"]], "artist": "Test Artist", "album": "unknow", "albumArtURI": "un_known"}})
        if c == "getPresetInfo": return self.send({"preset_num": 2, "preset_list": [{"number": 1, "name": "Morning Jazz"}, {"number": 2, "name": "Dinner"}]})
        LOG.append("wiim " + c)
        position()
        if ":loopmode:" in c: music["loop"] = c.rsplit(":", 1)[1]
        elif ":seek:" in c: music["pos"] = float(c.rsplit(":", 1)[1])
        elif c.endswith("pause"): music["status"] = "pause"
        elif c.endswith("next"): music["track"] = (music["track"] + 1) % 3
        elif c.endswith("prev"): music["track"] = (music["track"] - 1) % 3
        else: music["status"] = "play"
        self.send("OK")


class Queue(Web):
    """The WiiM's queue. Like the real one, it plays whatever is in the playlist it's given."""
    def do_POST(self):
        body = html.unescape(self.rfile.read(int(self.headers["Content-Length"])).decode())
        action = self.headers["SOAPACTION"].strip('"').split("#")[1]
        if action == "CreateQueue":
            music["list"] = re.search(r"playlists/([\w-]+):loadItems", body)[1]
            LOG.append("queue " + music["list"])
        elif action == "PlayQueueWithIndex":
            TRACKS[music["track"]] = "Playing " + music["list"]
            music["status"] = "play"
        self.send(f"<{action}Response><Id>tracks/{music.get('list', '')[2:]}</Id></{action}Response>")


class YouTube(Web):
    def do_GET(self):
        if self.path.startswith("/watch_videos"):
            self.send_response(303)
            self.send_header("Location", "/watch?list=TL" + self.path.split("video_ids=")[1])
            self.send_header("Content-Length", "0")
            self.end_headers()
        else:
            LOG.append("search " + re.search(r"[?&]q=([^&]*)", self.path)[1])
            self.send({"items": [{"id": {"videoId": f"vid{i}"}, "snippet": {"title": t, "channelTitle": "Linkin Park - Topic"}}
                                 for i, t in enumerate(["Numb", "Numb (Live)", "Don&#39;t Stay"])]})


class LogPage(Web):
    def do_GET(self): self.send(LOG)


socketserver.ThreadingTCPServer.allow_reuse_address = True
socketserver.ThreadingTCPServer.daemon_threads = True
wiim = ThreadingHTTPServer((HOST, 9443 + SHIFT), WiiM)
with tempfile.TemporaryDirectory() as d:
    key, cert = os.path.join(d, "k.pem"), os.path.join(d, "c.pem")
    subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", key, "-out", cert,
                    "-days", "3650", "-subj", "/CN=www.linkplay.com"], check=True, capture_output=True)
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.load_cert_chain(cert, key)
wiim.socket = ctx.wrap_socket(wiim.socket, server_side=True)
for s in (socketserver.ThreadingTCPServer((HOST, 9023 + SHIFT), Denon), ThreadingHTTPServer((HOST, 9080 + SHIFT), Audioflow), wiim,
          ThreadingHTTPServer((HOST, 9444 + SHIFT), Queue), ThreadingHTTPServer((HOST, 9445 + SHIFT), YouTube)):
    threading.Thread(target=s.serve_forever, daemon=True).start()
print("Fake devices running on", HOST, flush=True)
ThreadingHTTPServer(("127.0.0.1", 9099 + SHIFT), LogPage).serve_forever()

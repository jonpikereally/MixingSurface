#!/usr/bin/env python3
"""Uses the Raspberry Pi's settings page the way a browser would, then the way one shouldn't.

  python3 -I page.py PORT
"""
import http.client, json, socket, sys, threading, time

port = int(sys.argv[1]); bad = []
def check(ok, what):
    if not ok: bad.append(what); print("FAIL:", what)
def ask(method, path, body=None, **headers):
    c = http.client.HTTPConnection("127.0.0.1", port, timeout=8)
    h = {k.replace("_", "-"): v for k, v in headers.items()}
    if body is not None and "Content-Type" not in h: h["Content-Type"] = "application/json"
    c.request(method, path, body, h); r = c.getresponse(); d = r.read(); c.close()
    return r.status, d, r.headers
def change(what, **more):
    s, d, _ = ask("POST", "/change", json.dumps({"what": what, **more}))
    check(s == 200, f"{what}: {s}"); return json.loads(d)
def raw(data, wait=8):
    s = socket.create_connection(("127.0.0.1", port), timeout=wait)
    try:
        s.sendall(data); got = b""
        while (b := s.recv(65536)): got += b
    except (ConnectionError, TimeoutError): pass
    finally: s.close()
    return got

for path, kind in [("/", "text/html"), ("/page.css", "text/css"), ("/page.js", "text/javascript"), ("/icon.svg", "image/svg+xml"), ("/state", "application/json"), ("/monitor", "application/json"), ("/monitor/all", "application/json"), ("/log", "text/plain")]:
    s, d, h = ask("GET", path)
    check(s == 200 and h["Content-Type"].startswith(kind) and len(d) == int(h["Content-Length"]), f"GET {path}: {s}")
    check("default-src 'none'" in h["Content-Security-Policy"] and h["X-Content-Type-Options"] == "nosniff" and h["X-Frame-Options"] == "DENY" and h["Cache-Control"] == "no-store", f"{path}: security headers")
page = ask("GET", "/")[1].decode()
check("http://" not in page and "https://" not in page and "<script>" not in page and "style=" not in page, "the page needs nothing from outside")

for _ in range(50):                                             # it has just started
    state = json.loads(ask("GET", "/state")[1])
    if state["online"] and any(c.get("mixerName") for c in state["channels"]): break
    time.sleep(0.2)
check(state["online"] and state["mixer"] == "sq" and state["address"] == "127.0.0.1", "the state says what's connected")
check(state["make"] == "allen_heath" and [m["id"] for m in state["makes"]] == ["allen_heath", "violet_audio"], "the state exposes Make -> Profile choices")
check(state["surfaceModel"] == "xtouch_ext" and [x["id"] for x in state["surfaceModels"]] == ["xtouch_ext", "icon_p1m"], "the state exposes control surface models")
s_p1m = change("surfaceModel", text="icon_p1m")
check(s_p1m["surfaceModel"] == "icon_p1m" and "refused" not in s_p1m, "surfaceModel switches to icon_p1m")
change("surfaceModel", text="xtouch_ext")
# On a Raspberry Pi with the app installed, that one may be using a real Extender: MS-303, resource busy.
check([p["code"] for p in state["problems"] if "Resource busy" not in p["details"]] == ["MS-302"], f"and what's wrong: {state['problems']}")
check(next(c for c in state["channels"] if c["id"] == "ip1")["mixerName"] == "Vox", "the mixer's names are in it")

s = change("strip", mixer="sq", layer=0, strip=1, channel="ip9", name="<b>Kick</b>", colour=1)
check(s["layers"][0]["strips"][1] == "ip9" and s["labels"]["ip9"] == {"name": "<b>Kick</b>", "colour": 1} and "refused" not in s, "a change is made and shown")
st, cur_file, cur_hdrs = ask("GET", "/configuration")
cur_disp = cur_hdrs.get("Content-Disposition", "")
check(st == 200 and cur_hdrs["Content-Type"].startswith("application/json"), f"GET /configuration: {st}")
check("default-src 'none'" in cur_hdrs["Content-Security-Policy"] and cur_hdrs["X-Content-Type-Options"] == "nosniff" and cur_hdrs["X-Frame-Options"] == "DENY" and cur_hdrs["Cache-Control"] == "no-store", "/configuration security headers")
check("attachment;" in cur_disp and "MixingSurface-SQ.json" in cur_disp, f"/configuration attachment header: {cur_disp}")
check(json.loads(cur_file)["sq"]["layout"]["layers"][0]["strips"][1] == "ip9", "/configuration reflects unsaved edits")
s = change("strip", mixer="cq", layer=0, strip=1, channel="ip2")
check(s["refused"]["code"] == "MS-402" and s["layers"][0]["strips"][1] == "ip9", "a change for another mixer is refused")

# Live Monitor, Show Lock and Pause Mixer Link over HTTP
mon = json.loads(ask("GET", "/monitor")[1])
mon_all = json.loads(ask("GET", "/monitor/all")[1])
check(isinstance(mon["events"], list) and len(mon_all["events"]) >= len(mon["events"]), "monitor endpoints return decoded events")
s = change("showLock", on=True)
check(s["showLocked"] is True, "Show Lock turns on")
s = change("strip", mixer="sq", layer=0, strip=1, channel="ip2")
check(s["refused"]["code"] == "MS-402" and "Show Lock" in s["refused"]["details"] and s["layers"][0]["strips"][1] == "ip9", "Show Lock refuses strip edits")
s = change("pauseMixer", on=True)
check(s["refused"]["code"] == "MS-402" and not s["paused"], "Show Lock refuses pausing the mixer link")
s = change("reconnect")
check("refused" not in s, "Show Lock still allows Reconnect")
st, cur_locked, _ = ask("GET", "/configuration")
check(st == 200 and json.loads(cur_locked)["sq"]["layout"]["layers"][0]["strips"][1] == "ip9", "Show Lock still allows exporting current configuration")
s = change("showLock", on=False)
check(s["showLocked"] is False, "Show Lock turns off")
s = change("pauseMixer", on=True)
check(s["paused"] is True and s["online"] is False, "Pause Mixer Link disconnects from the mixer")
s = change("pauseMixer", on=False)
check(s["paused"] is False, "Resume Mixer Link resumes connecting")
for _ in range(50):
    state = json.loads(ask("GET", "/state")[1])
    if state["online"]: break
    time.sleep(0.2)
check(state["online"], "mixer reconnects after resuming")
check([p["id"] for p in state["configurationParts"]] == ["connection", "layers", "buses", "labels", "jobs", "pages", "options"], "state exposes configurationParts")
s = change("saveConfiguration", name="Café 100%")
check([(c["name"], c["current"]) for c in s["configurations"]] == [("Café 100%", True)], "a configuration is saved")
st, cur_named, cur_named_hdrs = ask("GET", "/configuration")
check(st == 200 and "filename*=UTF-8''Caf%C3%A9%20100%25.json" in cur_named_hdrs.get("Content-Disposition", ""), f"/configuration uses active config name: {cur_named_hdrs.get('Content-Disposition', '')}")
st, file, hdrs = ask("GET", "/configurations/Caf%C3%A9%20100%25")
disp = hdrs.get("Content-Disposition", "")
check(st == 200 and json.loads(file)["sq"]["layout"]["layers"][0]["strips"][1] == "ip9", "and can be downloaded")
check("attachment;" in disp and "filename=" in disp and "filename*=UTF-8''Caf%C3%A9%20100%25.json" in disp, f"download sets Content-Disposition attachment: {disp}")
change("restore", mixer="sq")
s = change("loadConfiguration", name="Café 100%", parts=["layers"])
check(s["layers"][0]["strips"][1] == "ip9" and s["online"] and "refused" not in s, "partial load of layers keeps mixer online")
s = change("loadConfiguration", name="Café 100%", parts=[])
check(s["refused"]["code"] == "MS-402", "empty parts list is refused")
s = change("loadConfiguration", name="Café 100%", parts=["bogus"])
check(s["refused"]["code"] == "MS-402", "unknown part is refused")
partial_file = json.loads(file.decode())
partial_file["sq"]["layout"]["jobs"] = {"knob press": "spill"}
s = change("openConfiguration", name="PartialJob", text=json.dumps(partial_file), parts=["jobs"])
check(s["online"] and next(j["job"] for j in s["jobs"] if j["key"] == "knob press") == "spill" and "refused" not in s, "partial open from file applies jobs")
change("restore", mixer="sq")
s = change("openConfiguration", name="Copy", text=file.decode())
check(s["layers"][0]["strips"][1] == "ip9" and s["online"], "and loaded from that file, still connected")
for p in ["/configurations/", "/configurations/..%2Fconfig", "/configurations/../config", "/configurations/%2e%2e%2fconfig", "/configurations/%ff", "/configurations/Nope", "/config.json", "/../config.json", "//etc/passwd"]:
    check(ask("GET", p)[0] == 404, f"GET {p} is refused")

find = json.dumps({"what": "reconnect"})
for why, want, got in [
    ("another site's name", 403, ask("GET", "/state", Host="evil.example")), ("another site's page", 403, ask("POST", "/change", find, Origin="http://evil.example")),
    ("a form", 415, ask("POST", "/change", find, Content_Type="text/plain")), ("not JSON", 400, ask("POST", "/change", "{oops")), ("a list", 400, ask("POST", "/change", "[]")),
    ("a number that isn't", 400, ask("POST", "/change", '{"what":"strip","layer":1e99}')), ("no such page", 404, ask("GET", "/admin")), ("the wrong way", 405, ask("DELETE", "/state")),
    ("the wrong way", 405, ask("GET", "/change")), ("too much", 413, ask("POST", "/change", "x" * 65537))]:
    check(got[0] == want, f"{why}: {got[0]}, expected {want}")
check(ask("POST", "/change", find, Origin=f"http://127.0.0.1:{port}")[0] == 200, "its own page may")
for junk in [b"\0" * 5000, b"GET / HTTP/9\r\n\r\n", b"\x16\x03\x01\x02\x00\x01\x00\x01\xfc\x03\x03" + b"\xff" * 400 + b"\r\n\r\n", b"x" * 20000]: raw(junk, 2) if b"\r\n\r\n" in junk or len(junk) > 8192 else None

# Many at once, some of which never finish what they're saying.
slow = [socket.create_connection(("127.0.0.1", port)) for _ in range(12)]
for x in slow: x.sendall(b"GET /state HTTP/1.1\r\nHost: localhost\r\n")
answers = []
def look():
    for _ in range(25):
        try: answers.append(ask("GET", "/state")[0])
        except OSError: answers.append(0)
many = [threading.Thread(target=look) for _ in range(8)]
began = time.time(); [t.start() for t in many]; [t.join() for t in many]
check(answers.count(200) == 200, f"200 looks with 12 stuck connections: {answers.count(200)} answered")
print(f"  200 looks at once: {time.time() - began:.1f} s")
for x in slow: x.settimeout(12)
check(all(x.recv(10) == b"" for x in slow), "the stuck ones are hung up on")
check(json.loads(ask("GET", "/state")[1])["online"], "and the mixer is still connected")
print(f"settings page: {'ok' if not bad else str(len(bad)) + ' FAILED'}")
sys.exit(1 if bad else 0)

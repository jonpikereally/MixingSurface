#!/usr/bin/env python3
"""End-to-end test of the SQ4U-style Personal Mix web interface against fake_dmix.py.

  python3 -I personal_mix.py <web_port> <dmix_log_path>
"""
import http.client, json, sys, time

port = int(sys.argv[1])
dmix_log = sys.argv[2]
bad = []

def check(ok, what):
    if not ok:
        bad.append(what)
        print("FAIL:", what)

def req(method, path, body=None, **headers):
    c = http.client.HTTPConnection("127.0.0.1", port, timeout=8)
    h = {k.replace("_", "-"): v for k, v in headers.items()}
    if body is not None and "Content-Type" not in h:
        h["Content-Type"] = "application/json"
    c.request(method, path, body, h)
    r = c.getresponse()
    d = r.read()
    c.close()
    return r.status, d, r.headers

def change(what, token=None, **more):
    h = {"X-Admin-Token": token} if token else {}
    s, d, _ = req("POST", "/change", json.dumps({"what": what, **more}), **h)
    return s, json.loads(d)

def action(body, token=None, cid="test-phone"):
    h = {"X-Client-Id": cid}
    if token:
        h["X-Mix-Token"] = token
    s, d, _ = req("POST", "/mix/action", json.dumps(body), **h)
    return s, json.loads(d)

# 1. Static assets & Range/206 wake-lock MP4
for path, kind in [("/mix", "text/html"), ("/mix/app.css", "text/css"), ("/mix/app.js", "text/javascript")]:
    s, d, h = req("GET", path)
    check(s == 200 and h["Content-Type"].startswith(kind), f"GET {path}: {s} {h.get('Content-Type')}")
    csp = h.get("Content-Security-Policy", "")
    check("default-src 'none'" in csp and "media-src 'self'" in csp, f"{path}: CSP {csp}")

html = req("GET", "/mix")[1].decode()
check("http://" not in html and "https://" not in html and "<script>" not in html and "style=" not in html, "personal mix HTML has no external URLs or inline script/style")

s_full, d_full, h_full = req("GET", "/mix/awake.mp4")
check(s_full == 200 and h_full["Content-Type"] == "video/mp4" and len(d_full) > 500, f"GET /mix/awake.mp4: {s_full} len={len(d_full)}")
s_rng, d_rng, h_rng = req("GET", "/mix/awake.mp4", Range="bytes=0-63")
check(s_rng == 206 and len(d_rng) == 64 and h_rng.get("Content-Range") == f"bytes 0-63/{len(d_full)}", f"Range /mix/awake.mp4: {s_rng} {h_rng.get('Content-Range')}")

# 2. Enable Personal Mix (defaults off on macOS, on on Linux) and wait for dMix online
check(change("pmixEnabled", on=True)[0] == 200, "enable Personal Mix")
for _ in range(50):
    s, d, _ = req("GET", "/mix/list")
    lst = json.loads(d)
    if lst.get("online") and any(a["index"] == 0 and a["stereo"] for a in lst.get("auxes", [])):
        break
    time.sleep(0.15)
check(lst.get("enabled") is True and lst.get("isDMix") is True and lst.get("online") is True, f"mix list online: {lst.get('online')} dmix={lst.get('isDMix')}")
aux_indices = [a["index"] for a in lst["auxes"]]
check(0 in aux_indices and 1 not in aux_indices and 2 in aux_indices, f"stereo right half collapsed: {aux_indices[:5]}")
a0 = next(a for a in lst["auxes"] if a["index"] == 0)
a2 = next(a for a in lst["auxes"] if a["index"] == 2)
check(a0["stereo"] is True and a0["label"] == "IEM 1" and a0["pairNumber"] == 2, f"a0 summary: {a0}")
check(a2["stereo"] is False and a2["label"] == "Wedge 1", f"a2 summary: {a2}")

# 3. Read state & send capped level / mute / pan / master / groups
s, st_raw, _ = req("GET", "/mix/state?aux=0", X_Client_Id="test-phone")
check(s == 200, f"GET /mix/state?aux=0: {s}")
st = json.loads(st_raw)
check(st["maxLevelDB"] == 0.0 and len(st["groups"]) == 4, f"initial state: max={st['maxLevelDB']} groups={len(st['groups'])}")

# Request +10 dB (norm=1.0) -> MUST be clamped to 0.00 dB!
check(action({"aux": 0, "action": "sendLevel", "channel": "ip1", "norm": 1.0})[0] == 200, "sendLevel ip1")
check(action({"aux": 0, "action": "sendMute", "channel": "ip1", "muted": True})[0] == 200, "sendMute ip1")
check(action({"aux": 0, "action": "sendPan", "channel": "ip1", "pan": 0.25})[0] == 200, "sendPan ip1 stereo")
check(action({"aux": 2, "action": "sendPan", "channel": "ip1", "pan": 0.25})[0] == 400, "sendPan rejected on mono aux 2")
check(action({"aux": 0, "action": "masterLevel", "norm": 1.0})[0] == 200, "masterLevel capped")
check(action({"aux": 0, "action": "masterMute", "muted": True})[0] == 200, "masterMute")
check(action({"aux": 0, "action": "groupLevels", "levels": [{"channel": "ip2", "norm": 1.0}]})[0] == 200, "groupLevels capped")
check(action({"aux": 0, "action": "sendLevel", "channel": "lr", "norm": 0.5})[0] == 400, "LR rejected")
check(action({"aux": 0, "action": "sendLevel", "channel": "aux1", "norm": 0.5})[0] == 400, "aux1 rejected")
check(action({"aux": 0, "action": "sendLevel", "channel": "dca1", "norm": 0.5})[0] == 400, "dca1 rejected")

new_groups = [
    {"id": "me", "name": "My Vox", "colour": 1, "channels": ["ip1"]},
    {"id": "band", "name": "Rest", "colour": 2, "channels": ["ip2"]},
]
check(action({"aux": 0, "action": "saveGroups", "groups": new_groups})[0] == 200, "saveGroups")
st2 = json.loads(req("GET", "/mix/state?aux=0", X_Client_Id="test-phone")[1])
check([g["name"] for g in st2["groups"]] == ["My Vox", "Rest"], f"groups persisted: {st2['groups']}")

time.sleep(0.3)
log_text = open(dmix_log).read()
check("SET i.0.aux.0.value 0.00" in log_text, "sendLevel clamped to 0.00 dB on wire")
check("SET i.0.aux.0.mute 1" in log_text, "sendMute sent on wire")
check("SET i.0.aux.0.pan 0.2500" in log_text, "sendPan sent on wire")
check("SET a.0.mix 0.00" in log_text, "masterLevel clamped to 0.00 dB on wire")
check("SET a.0.mute 1" in log_text, "masterMute sent on wire")
check("SET i.1.aux.0.value 0.00" in log_text, "groupLevels clamped to 0.00 dB on wire")

# Ensure NO forbidden console writes occurred
for line in log_text.splitlines():
    if not line.startswith("SET "):
        continue
    key = line.split()[1]
    bad_key = (
        key.startswith("m.") or ".comp." in key or ".eq." in key or ".gate." in key or ".geq." in key
        or (".aux." in key and not ".aux.0." in key)
    )
    check(not bad_key, f"forbidden dMix write: {line}")

# 4. Per-Aux PIN + token scope + rate limit
check(change("pmixAux", number=0, text="1234")[0] == 200, "set Aux 0 PIN")
check(req("GET", "/mix/state?aux=0")[0] == 401, "Aux 0 requires PIN")
check(action({"aux": 0, "action": "sendMute", "channel": "ip1", "muted": False})[0] == 401, "Aux 0 action requires PIN")
s, d, _ = req("POST", "/mix/auth", json.dumps({"aux": 0, "pin": "9999"}))
check(s == 401 and json.loads(d)["error"]["code"] == "MS-404", f"wrong Aux PIN is 401 MS-404: {s} {d}")
s, d, _ = req("POST", "/mix/auth", json.dumps({"aux": 0, "pin": "1234"}))
check(s == 200, f"right Aux PIN unlocks: {s}")
tok0 = json.loads(d)["token"]
check(req("GET", "/mix/state?aux=0", X_Mix_Token=tok0)[0] == 200, "Aux 0 token works on Aux 0")
# Give Aux 2 its own PIN and confirm Aux 0 token cannot unlock Aux 2
check(change("pmixAux", number=2, text="5678")[0] == 200, "set Aux 2 PIN")
check(req("GET", "/mix/state?aux=2", X_Mix_Token=tok0)[0] == 401, "Aux 0 token rejected on Aux 2")
# Rate limiting on Aux 2 (5 bad attempts -> 429)
for _ in range(5):
    req("POST", "/mix/auth", json.dumps({"aux": 2, "pin": "0000"}))
check(req("POST", "/mix/auth", json.dumps({"aux": 2, "pin": "5678"}))[0] == 429, "Aux 2 rate-limited after 5 bad PINs")

# 5. Engineer PIN protects /state and /change while /mix stays open
check(change("pmixEngineerPin", text="2468")[0] == 200, "set Engineer PIN")
check(req("GET", "/state")[0] == 401, "/state locked by Engineer PIN")
check(req("POST", "/change", json.dumps({"what": "reconnect"}))[0] == 401, "/change locked by Engineer PIN")
check(req("GET", "/mix/list")[0] == 200, "/mix/list stays open when Engineer PIN is set")
s, d, h = req("POST", "/auth", json.dumps({"pin": "2468"}))
check(s == 200, f"Engineer PIN unlocks: {s}")
admin_tok = json.loads(d)["token"]
check(req("GET", "/state", X_Admin_Token=admin_tok)[0] == 200, "/state works with Engineer token")
check(change("pmixEngineerPin", token=admin_tok, text="")[0] == 200, "clear Engineer PIN")
check(req("GET", "/state")[0] == 200, "/state open again after clearing Engineer PIN")

print(f"personal mix: {'ok' if not bad else str(len(bad)) + ' FAILED'}")
sys.exit(1 if bad else 0)

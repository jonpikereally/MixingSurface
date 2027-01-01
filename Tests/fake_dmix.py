#!/usr/bin/env python3
"""Pretend Violet Audio dMix 128 (VSKP TCP + Socket.IO v4 WebSocket) for the tests.

  python3 -I fake_dmix.py <vskp_port> <ws_port> [--log FILE]

Reads commands on stdin:
  set <key> <value>     update key & push to all VSKP subscribers
  vu <ch_index_1based> <byte>   push a VU frame with in.pre[idx]=byte
  select <prefix>       broadcast SELECT_CHANNEL over WebSocket
  drop                  close all VSKP clients
  quit                  exit
"""
import base64, hashlib, json, socket, struct, sys, threading, time

vskp_port = int(sys.argv[1])
ws_port = int(sys.argv[2])
log_path = sys.argv[sys.argv.index("--log") + 1] if "--log" in sys.argv else None
log_lock = threading.Lock()
def log(msg):
    if log_path:
        with log_lock:
            with open(log_path, "a") as f:
                f.write(msg + "\n")

if log_path:
    open(log_path, "w").close()

state_lock = threading.Lock()
store = {
    "version.fw": "3.0.6",
    "show": "TestShow",
    "snapshot": "Scene 1",
    "m.mix": "0",
    "m.mute": "0",
    "m.pan": "0.5",
    "m.solo": "0",
    "m.name": "Main LR",
    "m.color": "0",
    "m.eq.bypass": "0",
    "m.eq.b1.gain": "0",
    "m.eq.b1.freq": "100",
    "m.eq.b1.q": "1.414",
    "m.eq.b1.type": "bell",
    "m.comp.bypass": "1",
    "m.comp.thresh": "-20",
    "m.comp.ratio": "4",
    "m.comp.attack": "30",
    "m.comp.release": "250",
    "m.comp.gain": "0",
    "m.geq.bypass": "1",
}
for i in range(128):
    store[f"i.{i}.mix"] = "-200"
    store[f"i.{i}.mute"] = "0"
    store[f"i.{i}.pan"] = "0.5"
    store[f"i.{i}.solo"] = "0"
    store[f"i.{i}.name"] = f"Vox" if i == 0 else (f"Gtr" if i == 1 else "")
    store[f"i.{i}.color"] = "1" if i == 0 else ("6" if i == 1 else "0")
    store[f"i.{i}.linkedLR"] = "0"
    for a in range(8):
        store[f"i.{i}.aux.{a}.value"] = "-200"
        store[f"i.{i}.aux.{a}.mute"] = "0"
        store[f"i.{i}.aux.{a}.pan"] = "0.5"
store["i.0.mix"] = "0"
store["i.0.eq.hp.bypass"] = "1"
store["i.0.eq.hp.freq"] = "80"
store["i.0.eq.hp.slope"] = "12"
store["i.0.gate.bypass"] = "1"
store["i.0.gate.thresh"] = "-40"
store["i.0.gate.depth"] = "-60"
store["i.0.gate.attack"] = "1"
store["i.0.gate.hold"] = "50"
store["i.0.gate.release"] = "120"
store["i.0.comp.bypass"] = "1"
store["i.0.comp.thresh"] = "-20"
store["i.0.comp.ratio"] = "4"
store["i.0.comp.attack"] = "30"
store["i.0.comp.release"] = "250"
store["i.0.comp.gain"] = "0"
store["i.0.eq.bypass"] = "0"
for b in range(1, 5):
    store[f"i.0.eq.b{b}.gain"] = "0"
    store[f"i.0.eq.b{b}.freq"] = ["100", "400", "2000", "8000"][b - 1]
    store[f"i.0.eq.b{b}.q"] = "1.414"
store["i.0.eq.b1.type"] = "bell"
store["i.0.eq.b4.type"] = "bell"

for p, n in [("a", 32), ("s", 12), ("r", 12), ("f", 12), ("x", 16), ("v", 24)]:
    for i in range(n):
        store[f"{p}.{i}.mix"] = "0" if p in ("a", "s", "f", "x", "v") else "-200"
        store[f"{p}.{i}.mute"] = "0"
        store[f"{p}.{i}.pan"] = "0.5"
        store[f"{p}.{i}.solo"] = "0"
        store[f"{p}.{i}.name"] = ""
        store[f"{p}.{i}.color"] = "0"
for i in range(32):
    store[f"a.{i}.linkedLR"] = "0"
store["a.0.linkedLR"] = "1"
store["a.1.linkedLR"] = "2"
store["a.0.name"] = "IEM 1"
store["a.1.name"] = "IEM 1"
store["a.2.name"] = "Wedge 1"
for p in ("s", "r"):
    for i in range(12):
        for a in range(8):
            store[f"{p}.{i}.aux.{a}.value"] = "-200"
            store[f"{p}.{i}.aux.{a}.mute"] = "0"
            store[f"{p}.{i}.aux.{a}.pan"] = "0.5"
for i in range(31):
    store[f"a.0.geq.peak.{i}"] = "0"
    store[f"m.geq.peak.{i}"] = "0"
store["a.0.geq.bypass"] = "1"

specs = {
    "i.0.mix": '{"type":"double","min":-200,"max":10,"default":-200,"unit":"dB","desc":"Input 1 Fader"}',
    "m.mix": '{"type":"double","min":-200,"max":10,"default":0,"unit":"dB","desc":"Master Fader"}',
}

def matches(pattern, key):
    pp = pattern.split(".")
    kp = key.split(".")
    if "**" in pp:
        idx = pp.index("**")
        return kp[:idx] == pp[:idx] and (len(pp) == idx + 1 or kp[-1] == pp[-1])
    if len(pp) != len(kp): return False
    return all(a == "*" or a == b for a, b in zip(pp, kp))

vskp_clients = []
ws_clients = []
clients_lock = threading.Lock()

def push_vskp(key, val):
    line = (f"{key}={val}\n").encode()
    with clients_lock:
        for sock, subs in list(vskp_clients):
            if any(matches(p, key) for p in subs):
                try: sock.sendall(line)
                except OSError: pass

def handle_vskp(sock):
    subs = set()
    with clients_lock:
        vskp_clients.append((sock, subs))
    buf = ""
    try:
        while True:
            chunk = sock.recv(65536)
            if not chunk: break
            buf += chunk.decode("utf-8", "replace")
            while "\n" in buf:
                line, buf = buf.split("\n", 1)
                line = line.replace("\r", "").strip()
                if not line or line.startswith("#"): continue
                if line in ("quit", "exit", "bye"): return
                if line == "noop": continue
                if line.startswith("??"):
                    k = line[2:]
                    if k in specs: sock.sendall(f"??{k} {specs[k]}\n".encode())
                    else: sock.sendall(f"#error unknown key {k}\n".encode())
                elif line.startswith("?"):
                    pat = line[1:]
                    norm = pat.startswith("%")
                    if norm: pat = pat[1:]
                    with state_lock:
                        if pat == "i.0.mix" and norm:
                            sock.sendall(b"%i.0.mix=0.7647058824\n")
                        elif pat == "m.mix" and norm:
                            sock.sendall(b"%m.mix=0.7647058824\n")
                        else:
                            for k, v in list(store.items()):
                                if matches(pat, k):
                                    sock.sendall((f"{k}={v}\n").encode())
                elif line.startswith("+"):
                    pat = line[1:]
                    subs.add(pat)
                    with state_lock:
                        for k, v in list(store.items()):
                            if matches(pat, k):
                                sock.sendall((f"{k}={v}\n").encode())
                elif line.startswith("-"):
                    pat = line[1:]
                    subs.discard(pat)
                elif "=" in line:
                    k, v = line.split("=", 1)
                    log(f"SET {k} {v}")
                    with state_lock:
                        store[k] = v
                    push_vskp(k, v)
                else:
                    log(f"BAD {line}")
                    sock.sendall(f"#error bad {line}\n".encode())
    except OSError:
        pass
    finally:
        with clients_lock:
            vskp_clients[:] = [c for c in vskp_clients if c[0] is not sock]
        sock.close()

def ws_send(sock, text):
    data = text.encode("utf-8")
    hdr = bytearray([0x81])
    n = len(data)
    if n < 126: hdr.append(n)
    elif n < 65536: hdr.append(126); hdr += struct.pack("!H", n)
    else: hdr.append(127); hdr += struct.pack("!Q", n)
    sock.sendall(bytes(hdr) + data)

def broadcast_vu(in_levels=None):
    in_pre = bytearray(128)
    if in_levels:
        for idx, val in in_levels.items():
            if 0 <= idx < 128: in_pre[idx] = val
    m_pre = bytearray([180, 175])
    payload = {"cmd": "VU", "id": 0, "data": {
        "in.pre": base64.b64encode(bytes(in_pre)).decode(),
        "aux.pre": base64.b64encode(bytes(32)).decode(),
        "sub.pre": base64.b64encode(bytes(24)).decode(),
        "fx.pre": base64.b64encode(bytes(24)).decode(),
        "fxr.pre": base64.b64encode(bytes(24)).decode(),
        "mtx.pre": base64.b64encode(bytes(16)).decode(),
        "m.pre": base64.b64encode(bytes(m_pre)).decode(),
    }}
    msg = '42["message",' + json.dumps(payload) + ']'
    with clients_lock:
        for sock in list(ws_clients):
            try: ws_send(sock, msg)
            except OSError: pass

def handle_ws(sock):
    try:
        buf = b""
        while b"\r\n\r\n" not in buf:
            c = sock.recv(4096)
            if not c: return
            buf += c
        head, buf = buf.split(b"\r\n\r\n", 1)
        key = ""
        for line in head.decode("utf-8", "replace").splitlines():
            if line.lower().startswith("sec-websocket-key:"):
                key = line.split(":", 1)[1].strip()
        accept = base64.b64encode(hashlib.sha1((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode()).digest()).decode()
        resp = (
            "HTTP/1.1 101 Switching Protocols\r\n"
            "Upgrade: websocket\r\n"
            "Connection: Upgrade\r\n"
            f"Sec-WebSocket-Accept: {accept}\r\n\r\n"
        )
        sock.sendall(resp.encode())
        ws_send(sock, '0{"sid":"test","upgrades":[],"pingInterval":25000,"pingTimeout":10000}')
        with clients_lock:
            ws_clients.append(sock)
        while True:
            while len(buf) < 2:
                c = sock.recv(4096)
                if not c: return
                buf += c
            b0, b1 = buf[0], buf[1]
            op = b0 & 0x0F
            masked = (b1 & 0x80) != 0
            ln = b1 & 0x7F
            pos = 2
            if ln == 126:
                while len(buf) < 4: buf += sock.recv(4096)
                ln = struct.unpack("!H", buf[2:4])[0]; pos = 4
            elif ln == 127:
                while len(buf) < 10: buf += sock.recv(4096)
                ln = struct.unpack("!Q", buf[2:10])[0]; pos = 10
            mlen = 4 if masked else 0
            while len(buf) < pos + mlen + ln:
                c = sock.recv(4096)
                if not c: return
                buf += c
            payload = bytearray(buf[pos + mlen:pos + mlen + ln])
            if masked:
                mask = buf[pos:pos + 4]
                for i in range(len(payload)): payload[i] ^= mask[i & 3]
            buf = buf[pos + mlen + ln:]
            if op == 8: return
            if op == 1:
                text = payload.decode("utf-8", "replace")
                if text == "40":
                    ws_send(sock, "40")
                    broadcast_vu({0: 210})
                elif text == "2":
                    ws_send(sock, "3")
                elif text.startswith("42"):
                    try:
                        arr = json.loads(text[2:])
                        msg = arr[1]
                        if msg.get("cmd") == "SELECT_CHANNEL":
                            ch = msg.get("args", {}).get("channel", "")
                            log(f"SELECT {ch}")
                            out = '42["message",' + json.dumps(msg) + ']'
                            with clients_lock:
                                for other in list(ws_clients):
                                    try: ws_send(other, out)
                                    except OSError: pass
                        elif msg.get("cmd") == "INIT":
                            log("BAD INIT")
                    except Exception:
                        pass
    except OSError:
        pass
    finally:
        with clients_lock:
            ws_clients[:] = [c for c in ws_clients if c is not sock]
        sock.close()

def serve(port, handler):
    srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv.bind(("127.0.0.1", port))
    srv.listen(8)
    while True:
        conn, _ = srv.accept()
        threading.Thread(target=handler, args=(conn,), daemon=True).start()

threading.Thread(target=serve, args=(vskp_port, handle_vskp), daemon=True).start()
threading.Thread(target=serve, args=(ws_port, handle_ws), daemon=True).start()

def vu_loop():
    while True:
        time.sleep(0.15)
        broadcast_vu({0: 200})

threading.Thread(target=vu_loop, daemon=True).start()

for raw in sys.stdin:
    parts = raw.strip().split()
    if not parts: continue
    cmd = parts[0]
    if cmd == "quit": break
    elif cmd == "set" and len(parts) >= 3:
        k, v = parts[1], " ".join(parts[2:])
        with state_lock: store[k] = v
        push_vskp(k, v)
    elif cmd == "vu" and len(parts) >= 3:
        broadcast_vu({int(parts[1]) - 1: int(parts[2])})
    elif cmd == "select" and len(parts) >= 2:
        msg = '42["message",' + json.dumps({"cmd": "SELECT_CHANNEL", "args": {"channel": parts[1]}}) + ']'
        with clients_lock:
            for sock in list(ws_clients):
                try: ws_send(sock, msg)
                except OSError: pass
    elif cmd == "drop":
        with clients_lock:
            for sock, _ in list(vskp_clients):
                try: sock.close()
                except OSError: pass

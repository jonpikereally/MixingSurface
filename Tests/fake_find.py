#!/usr/bin/env python3
"""Answers the network search like two SQs and a CQ would, for the tests.

  python3 -I fake_find.py [port] [--log FILE]

Every question is logged; one it doesn't know is logged as BAD.
"""
import socket, sys

port = int(sys.argv[1]) if len(sys.argv) > 1 else 51320
log = open(sys.argv[sys.argv.index("--log") + 1], "w", buffering=1) if "--log" in sys.argv else None
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.bind(("127.0.0.1", port))
asked = {}
while True:
    q, who = s.recvfrom(2048)
    asked[q] = asked.get(q, 0) + 1
    if log: log.write(f"{'ASKED' if q in (b'SQ Find', b'CQ Find') else 'BAD'} {q}\n")
    if q == b"SQ Find" and asked[q] > 1: s.sendto(b"Stage SQ\0\0\0", who)        # the first question got lost
    if q == b"CQ Find": s.sendto(b"\0", who); s.sendto(b"CQ18T_0001\0", who); s.sendto(b"CQ18T_0001\0", who)

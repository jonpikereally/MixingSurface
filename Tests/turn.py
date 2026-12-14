"""Holds a port for as long as ./test.sh runs, so that two runs on one computer
take turns: they share ports and a build folder. Prints "go" when it's our turn."""
import os, socket, sys, time

parent, told = os.getppid(), False
s = socket.socket()
while True:
    try:
        s.bind(("127.0.0.1", 52300))
        break
    except OSError:
        if not told:
            print("Another test run is going. Waiting for it to finish…", file=sys.stderr, flush=True)
        told = True
        time.sleep(1)
        if os.getppid() != parent:
            sys.exit(1)
print("go", flush=True)
while os.getppid() == parent:
    time.sleep(1)

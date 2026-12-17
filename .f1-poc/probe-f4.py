# F4 probe: the CloudCoding listener on 127.0.0.1:47219 reads Content-Length then
# body.prefix(length). Pre-fix, a negative length (CL:-1) passed the "<= 64<<20"
# guard and trapped prefix(negative) -> SIGTRAP. Post-fix the guard rejects < 0.
# Takes the listener's PID so liveness is exact (no pgrep false positives).
import socket, sys, time, subprocess

PID = int(sys.argv[1])

def send(raw):
    s = socket.create_connection(("127.0.0.1", 47219), timeout=5)
    s.sendall(raw)
    time.sleep(0.4)
    try:
        s.settimeout(1.0)
        resp = s.recv(4096)
    except socket.timeout:
        resp = b""
    s.close()
    return resp

def alive():
    try:
        subprocess.run(["kill", "-0", str(PID)], check=True, capture_output=True)
        return True
    except subprocess.CalledProcessError:
        return False

try:
    resp = send(b"GET / HTTP/1.1\r\nHost: x\r\nContent-Length: 0\r\n\r\n")
    print("baseline CL:0 ->", (resp[:60] or b"(no response)").decode(errors="replace"))
except OSError as e:
    print("baseline: listener down:", e)
    sys.exit(2)

print("alive before:", alive())
resp = send(b"POST /v1/generate HTTP/1.1\r\nHost: x\r\nContent-Length: -1\r\n\r\n")
print("CL:-1 ->", (resp[:60] or b"(no response)").decode(errors="replace"))
time.sleep(0.5)
print("alive after CL:-1:", alive())
resp = send(b"POST /v1/generate HTTP/1.1\r\nHost: x\r\nContent-Length: 99999999\r\n\r\n")
print("CL:99999999 ->", (resp[:60] or b"(no response)").decode(errors="replace"))
time.sleep(0.5)
print("alive after large CL:", alive())
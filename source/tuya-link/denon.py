import socket, time, re
def den(cmd, wait=0.8):
    s = socket.create_connection(('192.168.1.3', 23), 3)
    s.sendall((cmd+'\r').encode()); time.sleep(wait); s.settimeout(0.6); buf=b''
    try:
        while True:
            c = s.recv(4096)
            if not c: break
            buf += c
    except Exception: pass
    s.close(); return [l for l in buf.decode(errors='ignore').split('\r') if l]

import socket, time
def den(cmd, wait=0.8):
    s = socket.create_connection(('192.168.1.3', 23), 3); s.sendall((cmd+'\r').encode()); time.sleep(wait); s.settimeout(0.6); buf=b''
    try:
        while True:
            c = s.recv(4096)
            if not c: break
            buf += c
    except Exception: pass
    s.close(); return [l for l in buf.decode(errors='ignore').split('\r') if l]
def ms(): return next((l for l in den('MS?') if l.startswith('MS') and 'MVMAX' not in l), None)
print("current:", ms())
for cmd in ('MSDOLBY DIGITAL','MSMOVIE'):
    den(cmd, 1.0); time.sleep(2.5); r = ms(); print("%-16s -> %s" % (cmd, r))
    if r and 'DOLBY' in r: print("restored to a Dolby mode"); break

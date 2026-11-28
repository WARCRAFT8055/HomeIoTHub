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
import time
print("PWON ->", den('PWON'))
t0=time.time()
while time.time()-t0 < 60:
    r = den('PW?')
    if 'PWON' in r: print("Denon ON after %ds" % (time.time()-t0)); break
    time.sleep(2)
time.sleep(4)
for q in ('MV?','SI?','MS?','MU?','ZM?'):
    r = den(q); print(q, '=>', [x for x in r if x[:2] in ('MV','SI','MS','MU','SY','SV','ZM','OP') ][:8])
print("SOURCES (SSFUN ?):")
for l in den('SSFUN ?', 1.5): print("  ", l)
print("SOURCE DELETE flags (SSSOD ?):")
for l in den('SSSOD ?', 1.5): print("  ", l)

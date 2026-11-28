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
def one(prefix, lines, excl='MAX'): return next((l for l in lines if l.startswith(prefix) and excl not in l), None)
def hdr(t): print("\n== %s" % t, flush=True)
hdr("POWER ON (projector reported already on)")
print("PWON ->", [l for l in den('PWON') if l.startswith(('PW','ZM','Z2'))])
t0=time.time()
while time.time()-t0<40:
    if 'PWON' in den('PW?'): break
    time.sleep(2)
print("Denon on after %ds" % (time.time()-t0)); time.sleep(4)
print("input:", one('SI', den('SI?')), "| volume:", one('MV', den('MV?')), "| mute:", one('MU', den('MU?')))
orig_ms = one('MS', den('MS?'), 'MVMAX'); print("mode:", orig_ms)
print("audio format:", [l for l in den('MS?') if l.startswith('SYSMI')])
hdr("MUTE (3s)")
den('MUON'); time.sleep(1); print("mute on  ->", one('MU', den('MU?'))); time.sleep(2)
den('MUOFF'); time.sleep(1); print("mute off ->", one('MU', den('MU?')))
hdr("VOLUME +0.5 / -0.5")
v0 = one('MV', den('MV?')); den('MVUP'); time.sleep(1); v1 = one('MV', den('MV?')); den('MVDOWN'); time.sleep(1); v2 = one('MV', den('MV?'))
print(v0, "->", v1, "->", v2)
hdr("SOURCES (PC is the original input)")
for name, cmd in (('MI','SIMPLAY'),('Jio','SIBD'),('HEOS','SINET'),('PC','SISAT/CBL')):
    den(cmd, 1.0); time.sleep(1.5); print("  %-5s %-11s -> %s" % (name, cmd, one('SI', den('SI?'))))
hdr("SOUND MODES")
for name, cmd in (('Direct','MSDIRECT'),('Pure Direct','MSPURE DIRECT'),('Stereo','MSSTEREO'),('Auto','MSAUTO')):
    den(cmd, 1.0); time.sleep(2.2); print("  %-12s -> %s" % (name, one('MS', den('MS?'), 'MVMAX')))
print("restore:", orig_ms); den(orig_ms, 1.0); time.sleep(2); print("  now ->", one('MS', den('MS?'), 'MVMAX'))
hdr("FINAL")
print("power:", [l for l in den('PW?') if l.startswith('PW')], "| input:", one('SI', den('SI?')), "| volume:", one('MV', den('MV?')), "| zone2:", den('Z2?')[:1])

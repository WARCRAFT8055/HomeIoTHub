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
def show(tag, r): print(tag, [x for x in r if x[:2] in ('SI','MS','MV','MU','PW','Z2')][:5])
print("== Zone 2:", den('Z2?')[:3])
orig_si = [x for x in den('SI?') if x.startswith('SI')][0]; print("original input:", orig_si)
orig_ms = [x for x in den('MS?') if x.startswith('MS') and 'MVMAX' not in x][0]; print("original mode :", orig_ms)
print("\n== SOURCE SWITCHING (2.5s each)")
for name, cmd in (('MI','SIMPLAY'),('Jio','SIBD'),('TV Audio','SITV'),('HEOS/NET','SINET'),('PC','SISAT/CBL')):
    r = den(cmd, 1.0); time.sleep(1.5); cur=[x for x in den('SI?') if x.startswith('SI')][:1]
    print("  %-9s -> %-12s reads back %s" % (name, cmd, cur))
print("\n== SOUND MODES (3s each)")
for name, cmd in (('Direct','MSDIRECT'),('Pure Direct','MSPURE DIRECT'),('Stereo','MSSTEREO'),('Auto','MSAUTO'),('Dolby Surround','MSDOLBY DIGITAL')):
    den(cmd, 1.0); time.sleep(2.2); cur=[x for x in den('MS?') if x.startswith('MS') and 'MVMAX' not in x][:1]
    print("  %-14s -> %-16s reads back %s" % (name, cmd, cur))
print("\n== restore original mode:", orig_ms)
den(orig_ms, 1.0); time.sleep(2); print("  now:", [x for x in den('MS?') if x.startswith('MS') and 'MVMAX' not in x][:1])
print("final input:", [x for x in den('SI?') if x.startswith('SI')][:1])

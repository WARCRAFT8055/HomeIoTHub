import json, time, socket, tinytuya
d = [x for x in json.load(open('tuya_devices.json')) if x['id']=='d787625a5a510b7e57yrmv'][0]
p = tinytuya.OutletDevice(d['id'], '192.168.1.13', d['local_key'], version=3.5)
p.set_socketPersistent(True); p.set_socketTimeout(3)
def watts(): return p.status()['dps']['19']/10
def den(cmd, wait=0.7):
    s = socket.create_connection(('192.168.1.3', 23), 3); s.sendall((cmd+'\r').encode()); time.sleep(wait)
    s.settimeout(0.5)
    try: out = s.recv(2048).decode(errors='ignore').replace('\r',' | ')
    except Exception: out = ''
    s.close(); return out
print("before: plug on=%s, %.1f W, Denon %s" % (p.status()['dps']['1'], watts(), den('PW?')))
print("Denon -> STANDBY:", den('PWSTANDBY'))
for i in range(12):
    time.sleep(2); w = watts(); pw = den('PW?')
    print("  t+%2ds  %.1f W  %s" % ((i+1)*2, w, pw))
    if 'STANDBY' in pw and w < 8: break
else:
    print("ABORT: Denon did not reach standby, plug left ON"); raise SystemExit
print("Plug -> OFF"); p.set_status(False, 1); time.sleep(1); print("  readback on=", p.status()['dps']['1'])
time.sleep(6)
print("Plug -> ON"); p.set_status(True, 1); time.sleep(1); print("  readback on=", p.status()['dps']['1'])
t0 = time.time()
while time.time()-t0 < 90:
    try:
        r = den('PW?'); 
        if r.strip(): print("Denon answered after %ds: %s | plug %.1f W" % (time.time()-t0, r, watts())); break
    except Exception: pass
    time.sleep(3)
else: print("Denon did not answer within 90s")

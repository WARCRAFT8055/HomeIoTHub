import json, re, socket, time, urllib.request, tinytuya
def hdr(t): print("\n=== %s ===" % t, flush=True)
# ---------- Denon ----------
def den(cmd, wait=0.8):
    s = socket.create_connection(('192.168.1.3', 23), 3); s.sendall((cmd+'\r').encode()); time.sleep(wait); s.settimeout(0.6); buf=b''
    try:
        while True:
            c = s.recv(4096)
            if not c: break
            buf += c
    except Exception: pass
    s.close(); return [l for l in buf.decode(errors='ignore').split('\r') if l]
def val(prefix, lines): return next((l for l in lines if l.startswith(prefix) and 'MAX' not in l), None)
hdr("DENON")
mv0 = val('MV', den('MV?')); print("volume now:", mv0)
print("mute on :", den('MUON')[:1], "->", val('MU', den('MU?'))); time.sleep(2)
print("mute off:", den('MUOFF')[:1], "->", val('MU', den('MU?')))
den('MVUP'); print("vol +0.5:", val('MV', den('MV?'))); den('MVDOWN'); print("vol -0.5:", val('MV', den('MV?')))
info = den('MS?'); print("audio info:", [l for l in info if l.startswith('SYS')])
print("zone2:", den('Z2?')[:3])
print("TV source selectable?", [l for l in den('SSSOD ?',1.2) if l.startswith('SSSODTV')], "(DEL = hidden in Denon input setup, so SITV is ignored)")
# ---------- WLED ----------
hdr("WLED")
B='http://192.168.1.4/json'
def get(p): return json.load(urllib.request.urlopen(B+p, timeout=6))
def post(d):
    r=urllib.request.Request(B+'/state', json.dumps(d).encode(), {'Content-Type':'application/json'}); return urllib.request.urlopen(r, timeout=6).read()
st=get('')['state']; print("state: on=%s bri=%s" % (st['on'], st['bri']))
post({"on":False}); time.sleep(2); print("off ->", get('')['state']['on']); post({"on":True}); time.sleep(1); print("on  ->", get('')['state']['on'])
try:
    pres = json.load(urllib.request.urlopen('http://192.168.1.4/presets.json', timeout=6)); print("presets:", {k:(v or {}).get('n') for k,v in pres.items() if k!='0'})
except Exception as e: print("presets read failed:", e)
# ---------- Tuya ----------
hdr("TUYA")
devs = {x['name']:x for x in json.load(open('tuya_devices.json'))}
plug = devs['AVR']; p = tinytuya.OutletDevice(plug['id'],'192.168.1.13',plug['local_key'],version=3.5); p.set_socketTimeout(3)
d = p.status()['dps']; print("AVR plug: on=%s  %.1f W  %.1f V  %.0f mA" % (d['1'], d['19']/10, d['20']/10, d['18']))
g = devs['Power hud HT']; gg = tinytuya.OutletDevice(g['id'],'192.168.1.10',g['local_key'],version=3.5); gg.set_socketTimeout(3)
d = gg.status()['dps']; print("2-gang: ch1(stereo)=%s ch2(WLED)=%s" % (d['1'], d['2']))
b = [v for k,v in devs.items() if k.startswith('Gaia')][0]; bb = tinytuya.BulbDevice(b['id'],'192.168.1.11',b['local_key'],version=3.3); bb.set_socketPersistent(True); bb.set_socketTimeout(3)
o = bb.status()['dps']; print("bulb before: on=%s mode=%s bright=%s" % (o['20'], o['21'], o['22']))
bb.set_value('21','colour'); bb.set_value('24','00f003e80190'); bb.set_value('20',True); print("bulb: blue ON 3s"); time.sleep(3)
bb.set_value('24','0000'+'03e8'+'0190'); print("bulb: red 3s"); time.sleep(3)
bb.set_value('20',False); time.sleep(0.5); bb.set_value('21',o['21']); bb.set_value('24',o['24']); bb.set_value('22',o['22'])
n = bb.status()['dps']; print("bulb restored: on=%s mode=%s bright=%s" % (n['20'], n['21'], n['22']))
# ---------- PC ----------
hdr("PC")
mac = bytes.fromhex('047C16C7134B'); pkt = b'\xff'*6 + mac*16
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
s.sendto(pkt, ('192.168.1.255', 9)); s.sendto(pkt, ('192.168.1.255', 7)); s.close()
print("magic packet sent to 192.168.1.255 (PC is on, so nothing visible should happen)")
for port in (1978,1979):
    try: socket.create_connection(('192.168.1.8',port),1.5).close(); print("Remote Mouse port %d: open" % port)
    except Exception: print("Remote Mouse port %d: closed" % port)

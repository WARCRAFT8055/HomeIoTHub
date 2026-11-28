import json, socket, time, subprocess, tinytuya
def den(cmd, wait=0.9):
    s = socket.create_connection(('192.168.1.3', 23), 3); s.sendall((cmd+'\r').encode()); time.sleep(wait); s.settimeout(0.6); buf=b''
    try:
        while True:
            c = s.recv(4096)
            if not c: break
            buf += c
    except Exception: pass
    s.close(); return [l for l in buf.decode(errors='ignore').split('\r') if l]
print("Denon:", [l for l in den('PW?') if l.startswith(('PW','ZM'))], [l for l in den('SI?') if l.startswith('SI')][:1], [l for l in den('MV?') if l.startswith('MV')][:1])
devs = {x['name']:x for x in json.load(open('tuya_devices.json'))}
g = devs['Power hud HT']; gg = tinytuya.OutletDevice(g['id'],'192.168.1.10',g['local_key'],version=3.5); gg.set_socketTimeout(3)
d = gg.status()['dps']; print("2-gang: ch1(stereo)=%s ch2(WLED)=%s" % (d['1'], d['2']))
p = devs['AVR']; pl = tinytuya.OutletDevice(p['id'],'192.168.1.13',p['local_key'],version=3.5); pl.set_socketTimeout(3)
d = pl.status()['dps']; print("AVR plug: on=%s %.1f W" % (d['1'], d['19']/10))
r = subprocess.run(['ping','-n','2','-w','1000','192.168.1.4'],capture_output=True,text=True).stdout.lower()
print("WLED ping:", 'ttl=' in r)

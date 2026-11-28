import json, tinytuya
devs = json.load(open('tuya_devices.json'))
print("scanning LAN for Tuya broadcasts (10s)...", flush=True)
found = tinytuya.deviceScan(False, 10)
byid = {v.get('gwId'): v for v in found.values()}
for d in devs:
    info = byid.get(d['id'])
    ip = info['ip'] if info else None
    ver = info.get('version') if info else None
    print(f"\n== {d['name']}  scan_ip={ip} ver={ver}")
    if not ip:
        print("   not seen in broadcast scan"); continue
    try:
        dev = tinytuya.Device(d['id'], ip, d['local_key'], version=float(ver or 3.3))
        dev.set_socketTimeout(4)
        st = dev.status()
        print("   status:", st)
    except Exception as e:
        print("   error:", e)

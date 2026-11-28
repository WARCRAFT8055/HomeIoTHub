import json, tinytuya
devs = json.load(open('tuya_devices.json'))
ip = '192.168.1.13'
for d in devs:
    for ver in (3.3, 3.4, 3.5, 3.1):
        try:
            dev = tinytuya.Device(d['id'], ip, d['local_key'], version=ver)
            dev.set_socketTimeout(3); dev.set_socketRetryLimit(1)
            st = dev.status()
            if st and 'dps' in st:
                print(f"MATCH {d['name']} @ {ip} ver={ver}: dps={st['dps']}"); break
            else:
                print(f"{d['name']} ver={ver}: {str(st)[:90]}")
        except Exception as e:
            print(f"{d['name']} ver={ver}: error {e}")

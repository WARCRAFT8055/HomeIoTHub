import json, tinytuya
devs = json.load(open('tuya_devices.json'))
for ip in ('192.168.1.10','192.168.1.11','192.168.1.13'):
    for d in devs:
        for ver in (3.5, 3.4, 3.3):
            try:
                dev = tinytuya.Device(d['id'], ip, d['local_key'], version=ver)
                dev.set_socketTimeout(3); dev.set_socketRetryLimit(1)
                st = dev.status()
                if st and 'dps' in st:
                    print(f"MATCH {ip} = {d['name']} ver={ver} dps={st['dps']}"); break
            except Exception as e:
                pass

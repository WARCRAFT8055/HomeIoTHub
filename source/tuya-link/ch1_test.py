import json, time, tinytuya
d = [x for x in json.load(open('tuya_devices.json')) if x['id']=='d7d1d5d26c376cfbcehqj6'][0]
g = tinytuya.OutletDevice(d['id'], '192.168.1.10', d['local_key'], version=3.5); g.set_socketPersistent(True); g.set_socketTimeout(3)
print("before: ch1=%s ch2=%s" % (g.status()['dps']['1'], g.status()['dps']['2']))
g.set_status(True, 1); time.sleep(0.6); print("STEREO (ch1) ON ->", g.status()['dps']['1']); time.sleep(6)
g.set_status(False, 1); time.sleep(0.6); print("STEREO (ch1) OFF ->", g.status()['dps']['1'])

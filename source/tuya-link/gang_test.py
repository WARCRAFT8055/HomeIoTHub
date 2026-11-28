import json, time, tinytuya
d = [x for x in json.load(open('tuya_devices.json')) if x['id']=='d7d1d5d26c376cfbcehqj6'][0]
g = tinytuya.OutletDevice(d['id'], '192.168.1.10', d['local_key'], version=3.5)
g.set_socketPersistent(True); g.set_socketTimeout(3)
def dps(): return g.status()['dps']
s = dps(); print("before: ch1=%s ch2=%s" % (s['1'], s['2']))
print("CH1 -> ON for 4s"); g.set_status(True, 1); time.sleep(0.5); print("  readback ch1=", dps()['1']); time.sleep(4)
g.set_status(False, 1); time.sleep(0.5); print("CH1 -> OFF; readback ch1=", dps()['1'])
time.sleep(3)
print("CH2 -> OFF for 4s"); g.set_status(False, 2); time.sleep(0.5); print("  readback ch2=", dps()['2']); time.sleep(4)
g.set_status(True, 2); time.sleep(0.5); print("CH2 -> ON; readback ch2=", dps()['2'])
s = dps(); print("after: ch1=%s ch2=%s" % (s['1'], s['2']))

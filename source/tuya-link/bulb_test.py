import json, time, tinytuya
d = [x for x in json.load(open('tuya_devices.json')) if x['name'].startswith('Gaia')][0]
b = tinytuya.BulbDevice(d['id'], '192.168.1.11', d['local_key'], version=3.3)
b.set_socketPersistent(True); b.set_socketTimeout(3)
orig = b.status()['dps']; print("before: on=%s bright=%s" % (orig['20'], orig['22']))
b.set_value('21', 'white'); b.set_value('22', 100); b.set_value('20', True); print("ON at 10%"); time.sleep(2)
for v in (250, 400, 550, 700):
    b.set_value('22', v); print("bright", v); time.sleep(1.2)
for v in (400, 200, 100):
    b.set_value('22', v); time.sleep(0.8)
b.set_value('20', False); time.sleep(1); b.set_value('22', orig['22'])
print("after:", b.status()['dps'])

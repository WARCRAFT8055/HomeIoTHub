import json, pathlib
devs = {d['id']: d for d in json.load(open('tuya-link/tuya_devices.json'))}
def enc(i):
    return "String.fromCharCodes(<int>[" + ",".join(str(ord(c)) for c in devs[i]['local_key']) + "])"
out = "// GENERATED from tuya_devices.json - contains device secrets, do not share this file.\n"
for name, i in (('AvrPlug','d787625a5a510b7e57yrmv'),('Gang','d7d1d5d26c376cfbcehqj6'),('Bulb','d7f5f0d52c968df063mne1')):
    out += "const k%sId = '%s';\nfinal k%sKey = %s;\n" % (name, i, name, enc(i))
pathlib.Path('home_control/lib/config/secrets.dart').write_text(out)
print("wrote secrets.dart for", len(devs), "devices")

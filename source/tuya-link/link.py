"""One-time Tuya/Smart Life link: QR login (read-only), then export device list with local keys."""
import json, sys, time, pathlib
import qrcode
from tuya_sharing import LoginControl, Manager, SharingTokenListener

USER_CODE = sys.argv[1]
CLIENT_ID = "HA_3y9q4ak7g4ephrvke"
SCHEMA = "haauthorize"
HERE = pathlib.Path(__file__).parent

lc = LoginControl()
resp = lc.qr_code(CLIENT_ID, SCHEMA, USER_CODE)
if not resp.get("success"):
    print("qr_code failed:", {k: v for k, v in resp.items() if k != "result"})
    sys.exit(1)
token = resp["result"]["qrcode"]
img = qrcode.make("tuyaSmart--qrLogin?token=" + token)
img.save(HERE / "qr.png")
print("QR_READY", flush=True)

deadline = time.time() + 300
result = None
while time.time() < deadline:
    ok, info = lc.login_result(token, CLIENT_ID, USER_CODE)
    if ok:
        result = info
        break
    time.sleep(3)
if not result:
    print("TIMEOUT: QR not approved in 5 minutes")
    sys.exit(2)
print("LOGIN_OK", flush=True)

class L(SharingTokenListener):
    def update_token(self, token_info):
        pass

endpoint = result["endpoint"]
mgr = Manager(CLIENT_ID, USER_CODE, result["terminal_id"], endpoint, result, L())
mgr.update_device_cache()

out = []
for dev in mgr.device_map.values():
    out.append({
        "id": dev.id, "name": dev.name, "product": dev.product_name,
        "category": dev.category, "online": dev.online,
        "local_key": dev.local_key, "ip": getattr(dev, "ip", None),
        "status": dev.status, "functions": list(dev.function.keys()),
    })
(HERE / "tuya_devices.json").write_text(json.dumps(out, indent=2))
for d in out:
    print(f"- {d['name']} | {d['product']} | cat={d['category']} | online={d['online']} | id={d['id']} | key={'yes' if d['local_key'] else 'NO'}")
print("DONE")

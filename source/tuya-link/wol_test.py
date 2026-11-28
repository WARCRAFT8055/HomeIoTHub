import socket, subprocess, time
MAC = bytes.fromhex('047C16C7134B'); PKT = b'\xff'*6 + MAC*16
def up(): return 'ttl=' in subprocess.run(['ping','-n','1','-w','800','192.168.1.8'],capture_output=True,text=True).stdout.lower()
def send():
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
    for port in (9, 7): s.sendto(PKT, ('192.168.1.255', port))
    s.sendto(PKT, ('255.255.255.255', 9)); s.close()
ts = lambda: time.strftime('%H:%M:%S')
print(ts(), "PC before:", "UP (not off yet!)" if up() else "down")
if up(): raise SystemExit("PC still answers ping, not sending")
send(); print(ts(), "magic packet sent (3 destinations)")
t0 = time.time(); resent = 0
while time.time()-t0 < 150:
    time.sleep(3)
    if up(): print(ts(), "PC answers ping after %ds" % (time.time()-t0)); break
    if (time.time()-t0) > 30 and resent < 2 and int(time.time()-t0) % 30 < 3: send(); resent += 1; print(ts(), "resent packet", resent)
else: print(ts(), "PC did not wake within 150s")

import socket, subprocess, time
MAC = bytes.fromhex('047C16C7134B'); WOL = b'\xff'*6 + MAC*16
ts = lambda: time.strftime('%H:%M:%S')
def up(): return 'ttl=' in subprocess.run(['ping','-n','1','-w','800','192.168.1.8'],capture_output=True,text=True).stdout.lower()
def wol():
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
    for port in (9,7): s.sendto(WOL, ('192.168.1.255', port))
    s.sendto(WOL, ('255.255.255.255', 9)); s.close()
print(ts(), "PC before:", "up" if up() else "DOWN - abort") 
if not up(): raise SystemExit
exec(open('rm_shutdown.py').read().split('if "--send"')[0])   # loads PACKET and PC
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.sendto(PACKET, PC); s.close()
print(ts(), "shutdown datagram sent (one time, no retry)")
t0 = time.time(); off = None
while time.time()-t0 < 90:
    time.sleep(2)
    if not up():
        off = time.time()-t0; print(ts(), "PC stopped answering after %ds" % off); break
if off is None:
    print(ts(), "PC still answering after 90s: the replay did NOT shut it down (no retry sent)"); raise SystemExit
time.sleep(15)   # let it finish powering off before the wake test
wol(); print(ts(), "wake packet sent")
t1 = time.time()
while time.time()-t1 < 150:
    time.sleep(3)
    if up(): print(ts(), "PC answers ping again after %ds" % (time.time()-t1)); break
else: print(ts(), "PC did not come back within 150s")

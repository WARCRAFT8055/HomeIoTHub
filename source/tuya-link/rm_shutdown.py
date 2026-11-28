"""Replay the single UDP datagram that the Remote Mouse phone app sent for 'Shutdown' (captured with pktmon on the PC).
Dry run by default; pass --send to actually send it.  Target: PC 192.168.1.8 UDP 1978."""
import socket, sys

PC = ('192.168.1.8', 1978)
PACKET = bytes.fromhex(
    "230000 4040 db4e 000000000000 1307 f180 7d2548d3 df3fec79 42bd3a36 a7637f62 82bc6424 569c9d82 300ec496 f6".replace(" ", "")
)
assert len(PACKET) == 46, len(PACKET)

if "--send" not in sys.argv:
    print("DRY RUN - would send %d bytes to %s:%d\n%s" % (len(PACKET), PC[0], PC[1], PACKET.hex(' ')))
    sys.exit(0)

s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.settimeout(2)
s.sendto(PACKET, PC)
print("sent %d bytes to %s:%d" % (len(PACKET), *PC))
try:
    print("reply:", len(s.recvfrom(2048)[0]), "bytes")
except socket.timeout:
    print("no reply (the PC replies to the phone's reply port, not to us)")

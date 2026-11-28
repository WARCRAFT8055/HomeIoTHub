import socket, time
def tryit(label, pkt):
    try:
        s = socket.create_connection(('192.168.1.9', 3629), 3); s.sendall(pkt); time.sleep(0.8); s.settimeout(1.0)
        try: r = s.recv(512)
        except Exception: r = b''
        s.close()
        print("%-34s -> %s" % (label, r.hex(' ') if r else '(no data)'))
        if len(r)>=16: print("%34s    status byte = 0x%02X, headers = %d" % ('', r[14], r[15]))
    except Exception as e: print(label, 'ERR', e)
ID = b'ESC/VP.net'
for ver in (0x10, 0x20):
    for typ, name in ((0x01,'HELLO'),(0x03,'CONNECT')):
        tryit("version 0x%02X %s" % (ver, name), ID + bytes([ver, typ, 0, 0, 0, 0]))
    time.sleep(1)

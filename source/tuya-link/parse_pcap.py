import struct, sys
sys.stdout.reconfigure(encoding='utf-8', errors='replace')
d = open('rm.pcapng','rb').read(); i = 0; n = 0
while i + 12 <= len(d):
    t, ln = struct.unpack_from('<II', d, i)
    if ln < 12: break
    body = d[i+8:i+ln-4]
    if t == 6:  # enhanced packet block
        iface, ts_hi, ts_lo, cap, orig = struct.unpack_from('<IIIII', body, 0)
        pkt = body[20:20+cap]; n += 1
        ts = ((ts_hi<<32)|ts_lo)/1e6
        et = struct.unpack_from('>H', pkt, 12)[0]
        if et == 0x0800:
            ihl = (pkt[14]&15)*4; proto = pkt[23]
            src = '.'.join(map(str, pkt[26:30])); dst = '.'.join(map(str, pkt[30:34]))
            l4 = 14+ihl
            if proto == 17:
                sp, dp, ul = struct.unpack_from('>HHH', pkt, l4); pay = pkt[l4+8:l4+ul]; pr='UDP'
            elif proto == 6:
                sp, dp = struct.unpack_from('>HH', pkt, l4); off = (pkt[l4+12]>>4)*4; pay = pkt[l4+off:14+struct.unpack_from('>H',pkt,16)[0]]; pr='TCP'; flags=pkt[l4+13]
            else: sp=dp=0; pay=b''; pr=str(proto)
            print("#%d t=%.3f %s %s:%d -> %s:%d  len=%d" % (n, ts, pr, src, sp, dst, dp, len(pay)))
            if pay: print("    hex:", pay.hex(' ')); print("    asc:", ''.join(chr(b) if 32<=b<127 else '.' for b in pay))
        else: print("#%d ethertype 0x%04x len %d" % (n, et, len(pkt)))
    i += ln
print("packets:", n)

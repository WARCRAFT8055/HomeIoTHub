// ignore_for_file: avoid_print
// Looks for TVs and streaming boxes that announce themselves on the local network (mDNS).
import 'dart:io';

import 'package:multicast_dns/multicast_dns.dart';

Future<void> main() async {
  // Windows has no reusePort and several adapters (VPN): bind plainly and join on the LAN adapter only.
  final client = MDnsClient(rawDatagramSocketFactory: (host, port, {bool? reuseAddress, bool? reusePort, int? ttl}) => RawDatagramSocket.bind(host, port, reuseAddress: true, reusePort: false, ttl: ttl ?? 1));
  await client.start(interfacesFactory: (type) async => (await NetworkInterface.list(type: type)).where((i) => i.addresses.any((a) => a.address.startsWith('192.168.1.'))).toList());
  for (final type in ['_androidtvremote2._tcp', '_googlecast._tcp', '_airplay._tcp', '_spotify-connect._tcp']) {
    print('--- $type');
    await for (final ptr in client.lookup<PtrResourceRecord>(ResourceRecordQuery.serverPointer('$type.local'), timeout: const Duration(seconds: 5))) {
      final name = ptr.domainName.split('.$type').first;
      var host = '?';
      var port = 0;
      await for (final srv in client.lookup<SrvResourceRecord>(ResourceRecordQuery.service(ptr.domainName), timeout: const Duration(seconds: 3))) {
        port = srv.port;
        await for (final ip in client.lookup<IPAddressResourceRecord>(ResourceRecordQuery.addressIPv4(srv.target), timeout: const Duration(seconds: 3))) {
          host = ip.address.address;
        }
      }
      print('  $name  $host:$port');
    }
  }
  client.stop();
  exit(0);
}

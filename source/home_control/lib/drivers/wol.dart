/// Wake-on-LAN and reachability checks.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

class WakeOnLan {
  static Uint8List magicPacket(String mac) {
    final hex = mac.replaceAll(RegExp(r'[^0-9a-fA-F]'), '');
    if (hex.length != 12)
      throw ArgumentError('MAC address must have 12 hex digits');
    final m = [
      for (var i = 0; i < 12; i += 2)
        int.parse(hex.substring(i, i + 2), radix: 16),
    ];
    return Uint8List.fromList([
      ...List<int>.filled(6, 0xFF),
      for (var i = 0; i < 16; i++) ...m,
    ]);
  }

  /// Sends the magic packet to the subnet broadcast address on ports 9 and 7.
  static Future<void> send(
    String mac, {
    String broadcast = '192.168.1.255',
  }) async {
    final packet = magicPacket(mac);
    final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    try {
      socket.broadcastEnabled = true;
      for (final port in const [9, 7]) {
        socket.send(packet, InternetAddress(broadcast), port);
      }
      socket.send(packet, InternetAddress('255.255.255.255'), 9);
    } finally {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      socket.close();
    }
  }
}

/// How a host was found to be alive.
enum SeenVia { ping, tcp, agent, none }

class Reach {
  /// True if a TCP connection to any of [ports] succeeds quickly.
  static Future<bool> tcp(
    String host,
    List<int> ports, {
    Duration timeout = const Duration(seconds: 1),
  }) async {
    for (final p in ports) {
      try {
        final s = await Socket.connect(host, p, timeout: timeout);
        s.destroy();
        return true;
      } catch (_) {}
    }
    return false;
  }

  /// A real ICMP ping through the system `ping` (works in an Android app, no root needed).
  static Future<bool> ping(
    String host, {
    Duration timeout = const Duration(seconds: 2),
  }) async {
    try {
      final ProcessResult r;
      if (Platform.isWindows) {
        r = await Process.run('ping', [
          '-n',
          '1',
          '-w',
          '${timeout.inMilliseconds}',
          host,
        ]).timeout(timeout + const Duration(seconds: 2));
        // Windows exits 0 even for "destination host unreachable" replies from the router.
        return r.exitCode == 0 && r.stdout.toString().contains('TTL=');
      }
      final exe = Platform.isAndroid ? '/system/bin/ping' : 'ping';
      r = await Process.run(exe, [
        '-c',
        '1',
        '-W',
        '${timeout.inSeconds.clamp(1, 5)}',
        host,
      ]).timeout(timeout + const Duration(seconds: 2));
      return r.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  /// A host that refuses a TCP connection is alive (a powered-off host never answers at all),
  /// so a refusal counts as a reply just like an accepted connection.
  static Future<bool> tcpAnswers(
    String host,
    int port, {
    Duration timeout = const Duration(milliseconds: 900),
  }) async {
    try {
      final s = await Socket.connect(host, port, timeout: timeout);
      s.destroy();
      return true;
    } on SocketException catch (e) {
      final code = e.osError?.errorCode;
      return code == 111 ||
          code == 10061 ||
          code == 61; // ECONNREFUSED on Linux/Android, Windows, macOS
    } catch (_) {
      return false;
    }
  }

  /// Ping and a few common Windows ports in parallel. Returns how the host answered.
  static Future<SeenVia> seen(
    String host, {
    List<int> ports = const [445, 135, 139, 3389, 5357],
  }) async {
    final results = await Future.wait<bool>([
      ping(host),
      for (final p in ports) tcpAnswers(host, p),
    ]);
    if (results.first) return SeenVia.ping;
    if (results.skip(1).any((r) => r)) return SeenVia.tcp;
    return SeenVia.none;
  }
}

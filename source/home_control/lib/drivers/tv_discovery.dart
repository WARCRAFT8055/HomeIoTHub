/// Finds TVs and streaming boxes that announce themselves on the local network (mDNS / Bonjour).
///
///  * Android TV and Google TV (Mi box, Sony, TCL, Nvidia Shield...) are found by probing the remote
///    port 6466 on every address of the subnet. These can be controlled by this app.
///  * `_googlecast._tcp` and `_airplay._tcp`: Chromecasts, Apple TVs, many smart TVs. They show up
///    in the list so you can see them, but the app has no remote protocol for them yet.
library;

import 'dart:async';
import 'dart:io';

import 'package:nsd/nsd.dart';

import '../core/app_log.dart';

class FoundTv {
  FoundTv(this.name, this.host, this.kind);
  final String name;
  final String host;

  /// 'androidtv' (controllable), 'cast' or 'airplay'.
  final String kind;
  bool get controllable => kind == 'androidtv';
}

// Android refuses to browse '_androidtvremote2._tcp' (its service name is over 15 characters), so Android TVs
// are found by probing the remote port instead. Cast and AirPlay devices are found by browsing.
const _types = {'_googlecast._tcp': 'cast', '_airplay._tcp': 'airplay'};

Future<bool> _open(String host, int port) async {
  try {
    final s = await Socket.connect(
      host,
      port,
      timeout: const Duration(milliseconds: 700),
    );
    s.destroy();
    return true;
  } catch (_) {
    return false;
  }
}

/// Every address on [subnet] (for example 192.168.1) that accepts connections on the TV remote port.
Future<List<String>> probeAndroidTvs(String subnet) async {
  final hits = <String>[];
  for (var start = 1; start < 255; start += 64) {
    await Future.wait([
      for (var i = start; i < start + 64 && i < 255; i++)
        () async {
          final host = '$subnet.$i';
          if (await _open(host, 6466)) hits.add(host);
        }(),
    ]);
  }
  hits.sort();
  return hits;
}

/// Listens for [window] and returns everything that answered, controllable ones first.
Future<List<FoundTv>> scanTvs({
  required String subnet,
  Set<String> skipHosts = const {},
  Duration window = const Duration(seconds: 6),
}) async {
  final found = <String, FoundTv>{};
  final probe = probeAndroidTvs(subnet);
  final discoveries = <Discovery>[];
  try {
    for (final e in _types.entries) {
      try {
        final d = await startDiscovery(
          e.key,
          autoResolve: true,
          ipLookupType: IpLookupType.v4,
        );
        discoveries.add(d);
        d.addServiceListener((service, status) {
          if (status != ServiceStatus.found) return;
          final ip =
              service.addresses
                  ?.where((a) => a.type.name == 'IPv4')
                  .map((a) => a.address)
                  .firstOrNull ??
              service.host;
          if (ip == null) return;
          final name = (service.name ?? ip).replaceAll(
            RegExp(r'\s*\(.*\)$'),
            '',
          );
          final key = '${e.value}|$ip';
          found[key] = FoundTv(name, ip, e.value);
          AppLog.I.add('tv', 'found ${e.value}: $name at $ip');
        });
      } catch (err) {
        AppLog.I.add('tv', 'scan for ${e.key} failed: $err');
      }
    }
    await Future<void>.delayed(window);
    for (final host in await probe) {
      found['androidtv|$host'] = FoundTv(
        'Android TV / Google TV',
        host,
        'androidtv',
      );
      AppLog.I.add('tv', 'found androidtv at $host');
    }
  } finally {
    for (final d in discoveries) {
      try {
        await stopDiscovery(d);
      } catch (_) {}
    }
  }
  // A box that is both controllable and announces itself over Cast is one device: keep its friendly name.
  for (final tv in found.values.where((t) => t.controllable).toList()) {
    final named = found.values
        .where((t) => !t.controllable && t.host == tv.host)
        .firstOrNull;
    if (named != null) {
      found['androidtv|${tv.host}'] = FoundTv(named.name, tv.host, 'androidtv');
      found.removeWhere((k, t) => !t.controllable && t.host == tv.host);
    }
  }
  final list = found.values.where((t) => !skipHosts.contains(t.host)).toList()
    ..sort(
      (a, b) => a.controllable == b.controllable
          ? a.name.compareTo(b.name)
          : (a.controllable ? -1 : 1),
    );
  AppLog.I.add('tv', 'scan done: ${list.length} found');
  return list;
}

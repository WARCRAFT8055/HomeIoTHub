// ignore_for_file: avoid_print
import 'dart:convert';
import 'dart:io';

Future<void> post(String label, Map<String, Object?> body, {required bool fixedLength}) async {
  final c = HttpClient();
  final req = await c.postUrl(Uri.parse('http://192.168.1.4/json/state'));
  final bytes = utf8.encode(jsonEncode(body));
  req.headers.contentType = ContentType.json;
  if (fixedLength) req.contentLength = bytes.length;
  req.add(bytes);
  final resp = await req.close();
  final text = await resp.transform(utf8.decoder).join();
  print('$label fixedLength=$fixedLength -> ${resp.statusCode} $text');
  c.close(force: true);
}

Future<void> main() async {
  final theme = {'on': true, 'bri': 110, 'seg': [{'id': 0, 'fx': 38, 'pal': 50, 'sx': 120, 'ix': 160}]};
  await post('theme', theme, fixedLength: false);
  await post('theme', theme, fixedLength: true);
  await post('power', {'on': true}, fixedLength: false);
  await post('power', {'on': true}, fixedLength: true);
  exit(0);
}

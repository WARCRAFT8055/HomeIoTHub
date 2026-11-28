import 'package:flutter_test/flutter_test.dart';
import 'package:home_control/drivers/denon.dart';
import 'package:home_control/drivers/wol.dart';

void main() {
  test('Denon status lines are parsed', () {
    final s = DenonAvr.parse([
      'PWON',
      'MV355',
      'MVMAX 73',
      'SISAT/CBL',
      'MUOFF',
      'MSDOLBY AUDIO-DSUR',
      'SYSMI Dolby Surround',
      'Z2OFF',
    ]);
    expect(s.isOn, isTrue);
    expect(s.volume, 35.5);
    expect(s.volumeMax, 73.0);
    expect(s.input, 'SAT/CBL');
    expect(s.mute, isFalse);
    expect(s.audioFormat, 'Dolby Surround');
    expect(s.zone2On, isFalse);
  });

  test('Denon standby is parsed', () {
    final s = DenonAvr.parse(['PWSTANDBY', 'MV35']);
    expect(s.isOn, isFalse);
    expect(s.volume, 35.0);
  });

  test('Wake-on-LAN magic packet is 102 bytes with 16 MAC repeats', () {
    final p = WakeOnLan.magicPacket('04:7C:16:C7:13:4B');
    expect(p.length, 102);
    expect(p.sublist(0, 6), List<int>.filled(6, 0xFF));
    expect(p.sublist(6, 12), [0x04, 0x7C, 0x16, 0xC7, 0x13, 0x4B]);
    expect(p.sublist(96, 102), [0x04, 0x7C, 0x16, 0xC7, 0x13, 0x4B]);
  });
}

import '../drivers/denon.dart';
import '../drivers/epson.dart';
import '../drivers/pc_agent.dart';
import '../drivers/tuya.dart';
import '../drivers/wled.dart';
import 'agent_token.dart';
import 'secrets.dart';

/// Description of the home setup. IPs are DHCP reservations on the router; they can be edited
/// in Settings and are stored on the phone.
class HomeConfig {
  HomeConfig({
    this.denonHost = '192.168.1.3',
    this.projectorHost = '192.168.1.9',
    this.wledHost = '192.168.1.4',
    this.pcHost = '192.168.1.8',
    this.pcMac = '04:7C:16:C7:13:4B',
    this.avrPlugHost = '192.168.1.13',
    this.gangHost = '192.168.1.10',
    this.bulbHost = '192.168.1.11',
    this.broadcast = '192.168.1.255',
    this.pcInput = 'SAT/CBL',
    this.miInput = 'MPLAY',
    this.standbyWattsLimit = 8.0,
    this.projectorOffByKey = true,
    this.wakeFadeSeconds = 90,
    this.shutdownFadeSeconds = 210,
    this.shutdownLightPercent = 80,
  });

  /// Wake: how long the WLED strip takes to dim and switch off once everything is ready.
  int wledFadeSeconds = 25;

  /// Shutdown: the room light starts at this brightness (percent) and rises from there.
  int shutdownStartPercent = 5;

  /// The Mi box (Android TV remote protocol): its address and whether the app is paired with it.
  String tvHost = '';
  bool tvPaired = false;

  String denonHost;
  String projectorHost;
  String wledHost;
  String pcHost;
  String pcMac;
  String avrPlugHost;
  String gangHost;
  String bulbHost;
  String broadcast;

  /// Denon input codes used by Wake: the PC input when the PC is up, the Mi input otherwise.
  String pcInput;
  String miInput;
  double standbyWattsLimit;

  /// Wake: how long the room light takes to fade out. The AVR needs about 70 s to boot and the
  /// projector about a minute to warm up, so 90 s ends around when the picture appears.
  int wakeFadeSeconds;

  /// Shutdown: how long the room light takes to come back up, and how bright it ends (percent).
  int shutdownFadeSeconds;
  int shutdownLightPercent;

  /// true: shutdown presses the projector power key (guarded by status checks);
  /// false: rely on the projector's own no-signal auto-off timer.
  bool projectorOffByKey;

  // 2-gang channels
  static const int gangStereo = 1;
  static const int gangWled = 2;

  // Wipro plug datapoints
  static const int plugSwitchDp = 1;
  static const int plugPowerDp = 19; // value in 0.1 W

  // Bulb datapoints
  static const int bulbSwitchDp = 20;
  static const int bulbModeDp = 21; // white | colour
  static const int bulbBrightDp = 22; // 10..1000
  static const int bulbTempDp = 23; // 0 warm .. 1000 cool
  static const int bulbColourDp =
      24; // hhhhssssvvvv hex: hue 0-360, sat 0-1000, value 0-1000

  DenonAvr denon() => DenonAvr(denonHost);
  EpsonProjector projector() => EpsonProjector(projectorHost);
  Wled wled() => Wled(wledHost);
  PcAgent pcAgent() => PcAgent(pcHost, kPcAgentToken);
  TuyaDevice avrPlug() => TuyaDevice(
    TuyaConfig(
      id: kAvrPlugId,
      host: avrPlugHost,
      localKey: kAvrPlugKey,
      version: 3.5,
    ),
  );
  TuyaDevice gang() => TuyaDevice(
    TuyaConfig(id: kGangId, host: gangHost, localKey: kGangKey, version: 3.5),
  );
  TuyaDevice bulb() => TuyaDevice(
    TuyaConfig(id: kBulbId, host: bulbHost, localKey: kBulbKey, version: 3.3),
  );
}

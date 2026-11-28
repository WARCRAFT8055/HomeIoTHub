import 'package:flutter/material.dart';

import '../config/devices.dart';
import '../core/controller.dart';
import '../core/scenes.dart';
import '../drivers/epson.dart';
import '../drivers/wol.dart';
import 'common.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key, required this.c});
  final HomeController c;

  /// The AVR is only called hung when the plug has been on for a while, the Denon has been
  /// silent for 4+ minutes AND it is drawing more than a standby load.
  bool get _avrLooksHung {
    final since = c.denonDownSince;
    if (c.denon != null ||
        c.avrPlugOn != true ||
        since == null ||
        c.sceneRunning)
      return false;
    if (DateTime.now().difference(since).inMinutes < 4) return false;
    final w = c.avrWatts;
    return w == null || w >= c.cfg.standbyWattsLimit;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) => RefreshIndicator(
        onRefresh: c.refresh,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            Text(
              'Home theater',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: _SceneButton(
                    c: c,
                    name: 'Wake',
                    icon: Icons.play_arrow_rounded,
                    primary: true,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _SceneButton(
                    c: c,
                    name: 'Shutdown',
                    icon: Icons.power_settings_new_rounded,
                    primary: false,
                  ),
                ),
              ],
            ),
            if (c.sceneRunning || c.log.isNotEmpty) _SceneCard(c: c),
            if (_avrLooksHung)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: OutlinedButton.icon(
                  onPressed: () async {
                    final ok = await confirm(
                      context,
                      'Power-cycle the AVR?',
                      'The plug goes off for 10 seconds, then on. The Denon has not answered for several minutes while drawing power.',
                    );
                    if (ok) c.runScene('Power-cycle AVR');
                  },
                  icon: const Icon(Icons.restart_alt),
                  label: const Text('AVR looks hung: power-cycle'),
                ),
              ),
            const SectionTitle('Devices'),
            _avr(),
            _projector(context),
            _pc(context),
            StatusTile(
              icon: Icons.speaker_group_outlined,
              title: 'Stereo',
              state: c.stereoOn == null
                  ? 'no answer'
                  : (c.stereoOn! ? 'on' : 'off'),
              detail: staleNote(c, 'gang'),
              good: c.stereoOn == null ? false : (c.stereoOn! ? true : null),
              trailing: PendingSwitch(
                value: c.stereoOn ?? false,
                // Independent of the scenes: Wake and Shutdown never touch channel 1, so it stays usable while they run.
                enabled: c.stereoOn != null,
                onChanged: (v) => c.confirmSwitch(
                  'gang',
                  'Stereo ${v ? 'on' : 'off'}',
                  () => c.cfg.gang().setSwitch(v, dp: HomeConfig.gangStereo),
                  () => c.stereoOn == v,
                ),
              ),
            ),
            StatusTile(
              icon: Icons.auto_awesome,
              title: 'WLED strip power',
              state: c.wledPowerOn == null
                  ? 'no answer'
                  : (c.wledPowerOn! ? 'on' : 'off'),
              detail: staleNote(c, 'gang'),
              good: c.wledPowerOn == null
                  ? false
                  : (c.wledPowerOn! ? true : null),
              trailing: PendingSwitch(
                value: c.wledPowerOn ?? false,
                enabled: c.wledPowerOn != null && !c.sceneRunning,
                onChanged: (v) => c.confirmSwitch(
                  'gang',
                  'WLED power ${v ? 'on' : 'off'}',
                  () => c.cfg.gang().setSwitch(v, dp: 2),
                  () => c.wledPowerOn == v,
                ),
              ),
            ),
            StatusTile(
              icon: Icons.lightbulb_outline,
              title: 'Room light',
              state: c.bulb == null
                  ? 'no answer (switch off?)'
                  : (c.bulb!.on ? 'on' : 'off'),
              detail: staleNote(c, 'bulb'),
              good: c.bulb == null ? false : (c.bulb!.on ? true : null),
              trailing: PendingSwitch(
                value: c.bulbOn ?? false,
                enabled: c.bulb != null && !c.sceneRunning,
                onChanged: (v) => c.confirmSwitch(
                  'bulb',
                  'Room light ${v ? 'on' : 'off'}',
                  () => c.cfg.bulb().setDps({'20': v}),
                  () => c.bulbOn == v,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                c.lastOk.isEmpty ? 'Reading devices...' : 'Pull down to refresh now. Detail of everything the app does is in Settings, Log.',
                style: Theme.of(context).textTheme.bodySmall,
                textAlign: TextAlign.center,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _avr() {
    final d = c.denon;
    final plug = c.avrPlugOn;
    String state;
    bool? good;
    if (plug == null) {
      state = 'plug does not answer';
      good = false;
    } else if (!plug) {
      state = 'plug off';
    } else if (d == null) {
      state = 'plug on, Denon not answering (booting takes about 70 s)';
      good = false;
    } else {
      state =
          'plug on${c.avrWatts == null ? '' : ', ${c.avrWatts!.toStringAsFixed(0)} W'}, Denon ${d.isOn ? 'on' : 'standby'}';
      good = d.isOn ? true : null;
    }
    return StatusTile(
      icon: Icons.surround_sound_outlined,
      title: 'AVR (Denon)',
      state: state,
      detail: staleNote(c, 'plug'),
      good: good,
    );
  }

  Widget _projector(BuildContext context) {
    final info = c.projectorInfo;
    final p = info.power;
    final text = switch (p) {
      EpsonPower.on => 'on',
      EpsonPower.notOn => 'off / cooling down',
      EpsonPower.unknown => 'status unreadable',
    };
    final readings = info.summary;
    final stale = staleNote(c, 'projector', after: 40);
    final detail = [
      if (readings.isNotEmpty) readings,
      if (stale != null) stale,
    ].join('\n');
    return StatusTile(
      icon: Icons.videocam_outlined,
      title: 'Projector (Epson)',
      state: text,
      detail: detail.isEmpty ? null : detail,
      good: p == EpsonPower.on
          ? true
          : (p == EpsonPower.unknown ? false : null),
      trailing: p == EpsonPower.unknown
          ? null
          : FilledButton.tonal(
              onPressed: c.sceneRunning
                  ? null
                  : () async {
                      final turningOn = p == EpsonPower.notOn;
                      final ok = await confirm(
                        context,
                        turningOn
                            ? 'Turn the projector on?'
                            : 'Turn the projector off?',
                        turningOn
                            ? 'Sends one power key press and checks the status. Never repeats.'
                            : 'Sends the power key twice (2 s apart), then checks the status. Never repeats.',
                      );
                      if (!ok || !context.mounted) return;
                      final messenger = ScaffoldMessenger.of(context);
                      messenger.showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Working... this can take up to a minute',
                          ),
                          duration: Duration(seconds: 4),
                        ),
                      );
                      final r = turningOn
                          ? await c.projectorOn()
                          : await c.projectorOffNow();
                      messenger
                        ..hideCurrentSnackBar()
                        ..showSnackBar(SnackBar(content: Text(r.message)));
                    },
              child: Text(p == EpsonPower.notOn ? 'Turn on' : 'Turn off'),
            ),
    );
  }

  Widget _pc(BuildContext context) {
    final seen = c.pcSeen;
    final agent = c.pcAgent;
    String state;
    if (seen == null) {
      state = 'checking...';
    } else if (agent != null) {
      state = 'on (helper answers)';
    } else {
      state = switch (seen) {
        SeenVia.ping => 'on (answers ping)',
        SeenVia.tcp => 'on (answers on a network port)',
        _ => 'no answer (off or asleep)',
      };
    }
    final String detail;
    if (agent != null) {
      detail = agent.locked
          ? 'At the sign-in screen: needs your PIN'
          : 'Signed in${agent.user.isEmpty ? '' : ' as ${agent.user}'}';
    } else if (c.pcUp == true) {
      detail = 'PC helper not answering (shutdown from the app needs it)';
    } else {
      detail = 'Checked by ping and by a few Windows ports';
    }
    return StatusTile(
      icon: Icons.computer,
      title: 'PC',
      state: state,
      detail: detail,
      good: c.pcUp == true ? true : null,
      trailing: c.pcUp == true
          ? null
          : FilledButton.tonal(
              onPressed: () async {
                await WakeOnLan.send(c.cfg.pcMac, broadcast: c.cfg.broadcast);
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text(
                        'Wake-on-LAN sent. The PC takes about 30 seconds.',
                      ),
                    ),
                  );
                }
              },
              child: const Text('Wake'),
            ),
    );
  }
}

class _SceneButton extends StatelessWidget {
  const _SceneButton({
    required this.c,
    required this.name,
    required this.icon,
    required this.primary,
  });
  final HomeController c;
  final String name;
  final IconData icon;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final busy = c.sceneRunning;
    final child = Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 30),
          const SizedBox(height: 4),
          Text(
            name,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
    Future<void> go() async {
      final choice = await _sceneDialog(context, c, name);
      if (choice != null) c.runScene(name, withPc: choice);
    }

    return primary
        ? FilledButton(onPressed: busy ? null : go, child: child)
        : FilledButton.tonal(onPressed: busy ? null : go, child: child);
  }
}

/// Asks before a scene starts and whether the PC takes part. Returns null when cancelled, else whether the PC takes part.
Future<bool?> _sceneDialog(
  BuildContext context,
  HomeController c,
  String name,
) {
  final wake = name == 'Wake';
  final pcUp = c.pcUp == true;
  final helper = c.pcAgent != null;
  // Wake: wake the PC unless it is already on. Shutdown: the PC stays on unless asked.
  var withPc = wake ? !pcUp : false;
  final look = wake ? null : c.prepareTonight();
  return showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        title: Text('$name now?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              wake
                  ? 'Starts the projector, fades the room light out over ${c.cfg.wakeFadeSeconds} s, switches the AVR on and picks the input. When everything is ready the WLED strip dims and goes off.'
                  : 'Turns the projector off, sends the Denon to standby, cuts the AVR plug once it is idle, powers the WLED strip, and brings the room light up to ${c.cfg.shutdownLightPercent}% over ${(c.cfg.shutdownFadeSeconds / 60).toStringAsFixed(1)} min.',
            ),
            const SizedBox(height: 8),
            if (wake && pcUp)
              const Text('The PC is already on, so the PC input is used.')
            else if (wake)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Wake the PC too?'),
                subtitle: Text(
                  withPc
                      ? 'Yes: Wake-on-LAN, then the PC input is selected when the AVR is on.'
                      : 'No: the MI input is selected when the AVR is on.',
                ),
                value: withPc,
                onChanged: (v) => setState(() => withPc = v),
              )
            else if (!pcUp)
              const Text('The PC is already off.')
            else
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Shut the PC down too?'),
                subtitle: Text(
                  helper
                      ? (withPc ? 'The PC is shut down.' : 'The PC stays on.')
                      : 'The PC helper is not answering, so this cannot be done from here yet.',
                ),
                value: withPc && helper,
                onChanged: helper ? (v) => setState(() => withPc = v) : null,
              ),
            if (!wake) ...[
              const SizedBox(height: 8),
              Card(
                child: ListTile(
                  dense: true,
                  title: const Text('Tonight WLED gets'),
                  subtitle: Text(
                    look == null
                        ? 'nothing (no look is selected)'
                        : '${look.name}  -  ${switch (c.lookMode) {
                            'random' => 'random',
                            'cycle' => 'in order',
                            _ => 'same every time',
                          }}',
                  ),
                ),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, withPc && (wake || helper)),
            child: Text(name),
          ),
        ],
      ),
    ),
  );
}

/// While a scene runs: only the finished steps and the one in progress. Everything else is in
/// the Settings log.
class _SceneCard extends StatelessWidget {
  const _SceneCard({required this.c});
  final HomeController c;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    Color color(LogLevel l) => switch (l) {
      LogLevel.ok => Colors.green,
      LogLevel.warn => Colors.orange,
      LogLevel.error => cs.error,
      LogLevel.info => cs.onSurfaceVariant,
    };
    IconData icon(LogLevel l) => switch (l) {
      LogLevel.ok => Icons.check_circle_outline,
      LogLevel.warn => Icons.warning_amber_rounded,
      LogLevel.error => Icons.error_outline,
      LogLevel.info => Icons.chevron_right,
    };
    final cur = c.currentStep;
    return Card(
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    c.sceneRunning
                        ? '${c.sceneName} running'
                        : 'Last run: ${c.sceneName}',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                if (c.sceneRunning)
                  TextButton(
                    onPressed: c.cancelScene,
                    child: const Text('Stop'),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            for (final e in c.doneSteps)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(icon(e.level), size: 16, color: color(e.level)),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        e.text,
                        style: TextStyle(
                          color: e.level == LogLevel.ok ? null : color(e.level),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            if (cur != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(top: 2),
                      child: SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        cur,
                        style: TextStyle(color: cs.onSurfaceVariant),
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 4),
            Text(
              'Only finished steps show here. Full detail: Settings, Log.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

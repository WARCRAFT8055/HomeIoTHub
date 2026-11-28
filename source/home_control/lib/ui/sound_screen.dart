import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/controller.dart';
import '../drivers/denon.dart';
import 'common.dart';
import 'volume_card.dart';

class SoundScreen extends StatefulWidget {
  const SoundScreen({super.key, required this.c});
  final HomeController c;

  @override
  State<SoundScreen> createState() => _SoundScreenState();
}

class _SoundScreenState extends State<SoundScreen> {
  HomeController get c => widget.c;

  bool _powerBusy = false;

  /// Small power button in the header: switches the main zone on or to standby. If the AVR plug is
  /// off it switches the plug on first (the Denon then boots to standby by itself in about 70 s).
  Widget _powerButton(BuildContext context, DenonState? d) {
    final plug = c.avrPlugOn;
    final on = d?.isOn == true;
    final usable =
        !c.sceneRunning && plug != null && (plug == false || d != null);
    if (_powerBusy) {
      return const SizedBox(
        width: 44,
        height: 44,
        child: Padding(
          padding: EdgeInsets.all(11),
          child: CircularProgressIndicator(strokeWidth: 2.5),
        ),
      );
    }
    return IconButton.filled(
      onPressed: usable ? () => _power(context) : null,
      style: IconButton.styleFrom(
        backgroundColor: on
            ? Colors.green.shade700
            : Theme.of(context).colorScheme.surfaceContainerHighest,
        foregroundColor: on
            ? Colors.white
            : Theme.of(context).colorScheme.onSurface,
      ),
      icon: const Icon(Icons.power_settings_new),
      tooltip: on
          ? 'Theatre to standby'
          : (plug == false ? 'Switch the AVR plug on' : 'Switch the Denon on'),
    );
  }

  Future<void> _power(BuildContext context) async {
    final plug = c.avrPlugOn;
    final d = c.denon;
    setState(() => _powerBusy = true);
    try {
      if (plug == false) {
        final ok = await c.confirmSwitch(
          'plug',
          'AVR plug on',
          () => c.cfg.avrPlug().setSwitch(true, dp: 1),
          () => c.avrPlugOn == true,
        );
        if (context.mounted) {
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(
              SnackBar(
                content: Text(
                  ok
                      ? 'AVR plug on. The Denon needs about 70 s to boot; press power again when it shows standby.'
                      : 'The plug did not confirm. Check the log in Settings.',
                ),
              ),
            );
        }
      } else if (d != null) {
        final on = d.isOn;
        final ok = await c.confirmSwitch(
          'denon',
          on ? 'Theatre standby' : 'Theatre on',
          () => on ? c.cfg.denon().standby() : c.cfg.denon().powerOn(),
          () => c.denon?.isOn == !on,
        );
        if (!ok && context.mounted) {
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(
              const SnackBar(
                content: Text(
                  'The Denon did not confirm. Check the log in Settings.',
                ),
              ),
            );
        }
      }
    } finally {
      if (mounted) setState(() => _powerBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final d = c.denon;
        final plug = c.avrPlugOn;
        final top = plug == false
            ? 'AVR plug is off'
            : (d == null
                  ? 'Denon not answering'
                  : 'Denon ${d.isOn ? 'on' : 'standby'}');
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            Row(
              children: [
                OutlinedButton.icon(
                  onPressed: () => _avrSheet(context),
                  icon: const Icon(Icons.home_rounded),
                  label: const Text('AVR'),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    top,
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
                _powerButton(context, d),
              ],
            ),
            const SizedBox(height: 6),
            if (d == null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 32),
                child: Column(
                  children: [
                    const Icon(Icons.speaker_outlined, size: 56),
                    const SizedBox(height: 12),
                    Text(
                      plug == false
                          ? 'Press the power button (top right) to switch the AVR plug on.'
                          : 'The Denon is not answering. It may still be booting (about 70 seconds).',
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              )
            else
              ..._body(context, d),
          ],
        );
      },
    );
  }

  List<Widget> _body(BuildContext context, DenonState d) {
    final on = d.isOn;
    return [
      VolumeCard(c: c),
      const SizedBox(height: 10),
      _DenonPad(
        enabled: on,
        eco: d.eco,
        muted: d.mute ?? false,
        onKey: (k) => runQuick(context, c, k.name, () => c.cfg.denon().key(k)),
        onEco: () => runAction(
          context,
          c,
          'Eco',
          () => c.cfg.denon().setEco(
            d.eco == 'OFF' ? 'ON' : (d.eco == 'ON' ? 'AUTO' : 'OFF'),
          ),
        ),
        onMute: () => runAction(
          context,
          c,
          'Mute',
          () => c.cfg.denon().setMute(!(d.mute ?? false)),
        ),
      ),
      const SizedBox(height: 12),
      _keyRow(context, d),
    ];
  }

  static bool _isCurrent(DenonSoundMode m, DenonState d) => (d.soundMode ?? '')
      .toUpperCase()
      .replaceAll(' ', '')
      .contains(
        m.command.replaceFirst('MS', '').toUpperCase().replaceAll(' ', ''),
      );

  /// One row of four coloured keys, like the colour keys on a remote:
  ///   green  = the current input (tap to choose another, by the names set on the AVR)
  ///   blue, red, yellow = sound modes (default Music, Movie, Auto; press and hold to change one)
  Widget _keyRow(BuildContext context, DenonState d) {
    // Same dark keys as the remote pad above; no colours.
    const blue = Color(0xFF202225),
        red = Color(0xFF202225),
        green = Color(0xFF202225),
        yellow = Color(0xFF202225);
    final on = d.isOn;
    final inputName =
        c.inputs
            .where((i) => i.code == d.input)
            .map((i) => i.label)
            .firstOrNull ??
        d.input ??
        '?';

    Widget key({
      required Color colour,
      required Widget child,
      required VoidCallback? onTap,
      VoidCallback? onLong,
      bool current = false,
    }) => Expanded(
      child: Opacity(
        opacity: on ? 1 : 0.4,
        child: Material(
          color: colour,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: onTap,
            onLongPress: onLong,
            child: Container(
              height: 60,
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 4),
              decoration: current
                  ? BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.white, width: 3),
                    )
                  : null,
              child: child,
            ),
          ),
        ),
      ),
    );

    Widget modeKey(int slot, Color colour, {bool darkText = false}) {
      final mode = denonSoundModes.firstWhere(
        (m) => m.label == c.modeKeys[slot],
        orElse: () => denonSoundModes.first,
      );
      return key(
        colour: colour,
        current: _isCurrent(mode, d),
        onTap: on
            ? () => runAction(
                context,
                c,
                'Sound mode ${mode.label}',
                () => c.cfg.denon().setSoundMode(mode.command),
              )
            : null,
        onLong: () async {
          final pick = await pickFromList(context, 'sound modes', [
            for (final m in denonSoundModes) m.label,
          ], selected: denonSoundModes.indexOf(mode));
          if (pick != null) {
            c.modeKeys[slot] = denonSoundModes[pick].label;
            await c.saveSettings();
          }
        },
        child: Text(
          mode.label,
          textAlign: TextAlign.center,
          maxLines: 2,
          style: TextStyle(
            color: darkText ? Colors.black : Colors.white,
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF43474C),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          key(
            colour: green,
            onTap: on && c.inputs.isNotEmpty
                ? () async {
                    final pick = await pickFromList(context, 'inputs', [
                      for (final i in c.inputs) i.label,
                    ], selected: c.inputs.indexWhere((i) => i.code == d.input));
                    if (pick != null && context.mounted)
                      await runAction(
                        context,
                        c,
                        'Input ${c.inputs[pick].label}',
                        () => c.cfg.denon().selectInput(c.inputs[pick].code),
                      );
                  }
                : null,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Input',
                  style: TextStyle(color: Colors.white70, fontSize: 11),
                ),
                Text(
                  inputName,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          modeKey(0, blue),
          const SizedBox(width: 8),
          modeKey(1, red),
          const SizedBox(width: 8),
          modeKey(2, yellow),
        ],
      ),
    );
  }

  Future<void> _avrSheet(BuildContext context) {
    return showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => ListenableBuilder(
        listenable: c,
        builder: (ctx, _) {
          final d = c.denon;
          final plug = c.avrPlugOn;
          String nameOf(String? code) =>
              c.inputs
                  .where((i) => i.code == code)
                  .map((i) => i.label)
                  .firstOrNull ??
              code ??
              '';
          final z2 = d?.zone2On == true;
          return SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('AVR power', style: Theme.of(ctx).textTheme.titleLarge),
                  Text(
                    'Denon X3800H',
                    style: Theme.of(ctx).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('AVR plug'),
                    subtitle: Text(
                      plug == null
                          ? 'does not answer'
                          : (plug
                                ? 'on${c.avrWatts == null ? '' : '  -  ${c.avrWatts!.toStringAsFixed(0)} W drawing'}'
                                : 'off'),
                    ),
                    trailing: PendingSwitch(
                      value: plug ?? false,
                      enabled: plug != null && !c.sceneRunning,
                      onChanged: (v) async {
                        if (!v &&
                            (d?.isOn == true ||
                                (c.avrWatts ?? 0) >= c.cfg.standbyWattsLimit)) {
                          final ok = await confirm(
                            ctx,
                            'Cut the AVR plug?',
                            'The Denon is not in standby (under ${c.cfg.standbyWattsLimit.toStringAsFixed(0)} W). Cutting power now is not a clean shutdown.',
                            yes: 'Cut power',
                          );
                          if (!ok) return true;
                        }
                        return c.confirmSwitch(
                          'plug',
                          'AVR plug ${v ? 'on' : 'off'}',
                          () => c.cfg.avrPlug().setSwitch(v, dp: 1),
                          () => c.avrPlugOn == v,
                        );
                      },
                    ),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Theatre (main zone)'),
                    subtitle: Text(
                      plug == false
                          ? 'no power'
                          : (d == null
                                ? 'not answering'
                                : (d.isOn
                                      ? 'on  -  input ${nameOf(d.input)}'
                                      : 'standby')),
                    ),
                    trailing: PendingSwitch(
                      value: d?.isOn ?? false,
                      enabled: d != null && !c.sceneRunning,
                      onChanged: (v) => c.confirmSwitch(
                        'denon',
                        v ? 'Theatre on' : 'Theatre standby',
                        () => v
                            ? c.cfg.denon().powerOn()
                            : c.cfg.denon().standby(),
                        () => c.denon?.isOn == v,
                      ),
                    ),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Zone 2'),
                    subtitle: Text(
                      d == null
                          ? '-'
                          : (z2
                                ? 'on  -  ${nameOf(d.zone2Source)}'
                                : 'off  -  pick an input to switch it on'),
                    ),
                    trailing: PendingSwitch(
                      value: z2,
                      enabled:
                          d != null &&
                          !c.sceneRunning &&
                          (z2 || c.inputs.isNotEmpty),
                      onChanged: (v) => c.confirmSwitch(
                        'denon',
                        v ? 'Zone 2 on' : 'Zone 2 off',
                        () => v
                            ? c.cfg.denon().zone2On(
                                d?.zone2Source ?? c.inputs.first.code,
                              )
                            : c.cfg.denon().zone2Off(),
                        () => c.denon?.zone2On == v,
                      ),
                    ),
                  ),
                  if (d != null) ...[
                    Text(
                      'Input for Zone 2',
                      style: Theme.of(ctx).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final i in c.inputs)
                          ChoiceChip(
                            label: Text(i.label),
                            selected: z2 && d.zone2Source == i.code,
                            onSelected: (_) => c.confirmSwitch(
                              'denon',
                              'Zone 2 input ${i.label}',
                              () => c.cfg.denon().zone2On(i.code),
                              () =>
                                  c.denon?.zone2Source == i.code &&
                                  c.denon?.zone2On == true,
                            ),
                          ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 8),
                  Text(
                    'Shutdown does it in this order: Theatre to standby, then the plug once the draw is under ${c.cfg.standbyWattsLimit.toStringAsFixed(0)} W.',
                    style: Theme.of(ctx).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// The Denon remote's key pad, laid out like the real one: Info, Option, Back and Setup are round;
/// the arrows and Enter are square. Eco and Mute sit underneath.
class _DenonPad extends StatelessWidget {
  const _DenonPad({
    required this.enabled,
    required this.eco,
    required this.muted,
    required this.onKey,
    required this.onEco,
    required this.onMute,
  });
  final bool enabled;
  final String? eco;
  final bool muted;
  final void Function(DenonKey) onKey;
  final VoidCallback onEco;
  final VoidCallback onMute;

  static const _panel = Color(0xFF43474C);
  static const _key = Color(0xFF202225);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _panel,
        borderRadius: BorderRadius.circular(14),
      ),
      child: LayoutBuilder(
        builder: (context, bc) {
          const gap = 12.0;
          final cell = math.min(80.0, (bc.maxWidth - 2 * gap) / 3);
          Widget key({
            String? label,
            IconData? icon,
            required DenonKey k,
            bool round = false,
          }) => Opacity(
            opacity: enabled ? 1 : 0.4,
            child: SizedBox(
              width: cell,
              height: cell,
              child: Material(
                color: _key,
                shape: round
                    ? const CircleBorder()
                    : RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                child: InkWell(
                  customBorder: round
                      ? const CircleBorder()
                      : RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                  onTap: enabled ? () => onKey(k) : null,
                  child: Center(
                    child: icon != null
                        ? Icon(icon, color: Colors.white, size: 24)
                        : Text(
                            label!,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13,
                            ),
                          ),
                  ),
                ),
              ),
            ),
          );
          Widget row(List<Widget> w) => Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 0; i < w.length; i++) ...[
                if (i > 0) const SizedBox(width: gap),
                w[i],
              ],
            ],
          );
          Widget pill(
            String text,
            IconData icon,
            VoidCallback f, {
            bool hot = false,
          }) => Opacity(
            opacity: enabled ? 1 : 0.4,
            child: Material(
              color: hot ? const Color(0xFF0E6B83) : _key,
              borderRadius: BorderRadius.circular(24),
              child: InkWell(
                borderRadius: BorderRadius.circular(24),
                onTap: enabled ? f : null,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 9,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(icon, color: Colors.white, size: 16),
                      const SizedBox(width: 8),
                      Text(text, style: const TextStyle(color: Colors.white)),
                    ],
                  ),
                ),
              ),
            ),
          );
          return Column(
            children: [
              row([
                key(label: 'INFO', k: DenonKey.info, round: true),
                key(icon: Icons.keyboard_arrow_up, k: DenonKey.up),
                key(label: 'OPTION', k: DenonKey.option, round: true),
              ]),
              const SizedBox(height: gap),
              row([
                key(icon: Icons.chevron_left, k: DenonKey.left),
                key(label: 'ENTER', k: DenonKey.enter),
                key(icon: Icons.chevron_right, k: DenonKey.right),
              ]),
              const SizedBox(height: gap),
              row([
                key(label: 'BACK', k: DenonKey.back, round: true),
                key(icon: Icons.keyboard_arrow_down, k: DenonKey.down),
                key(label: 'SETUP', k: DenonKey.setup, round: true),
              ]),
              const SizedBox(height: 10),
              row([
                pill(
                  'ECO: ${eco == null ? '?' : eco!.toLowerCase()}',
                  Icons.eco_outlined,
                  onEco,
                ),
                pill(
                  muted ? 'MUTED' : 'MUTE',
                  muted ? Icons.volume_off : Icons.volume_mute,
                  onMute,
                  hot: muted,
                ),
              ]),
            ],
          );
        },
      ),
    );
  }
}

import 'package:flutter/material.dart';

import '../config/devices.dart';
import '../core/controller.dart';
import '../drivers/wled.dart';
import 'common.dart';

/// Tuya colour string: hue 0-360, saturation 0-1000, value 0-1000, each as 4 hex digits.
String tuyaColour(double hue, double sat, double val) =>
    '${hue.round().toRadixString(16).padLeft(4, '0')}${sat.round().toRadixString(16).padLeft(4, '0')}${val.round().toRadixString(16).padLeft(4, '0')}';

({double h, double s, double v})? parseTuyaColour(String? hex) {
  if (hex == null || hex.length != 12) return null;
  final h = int.tryParse(hex.substring(0, 4), radix: 16);
  final s = int.tryParse(hex.substring(4, 8), radix: 16);
  final v = int.tryParse(hex.substring(8), radix: 16);
  if (h == null || s == null || v == null) return null;
  return (
    h: h.toDouble().clamp(0, 360),
    s: s.toDouble().clamp(0, 1000),
    v: v.toDouble().clamp(10, 1000),
  );
}

Color _hsv(double h, double s, double v) => HSVColor.fromAHSV(
  1,
  h % 360,
  (s / 1000).clamp(0, 1),
  (v / 1000).clamp(0, 1),
).toColor();

const _hueColours = [
  Color(0xFFFF0000),
  Color(0xFFFFFF00),
  Color(0xFF00FF00),
  Color(0xFF00FFFF),
  Color(0xFF0000FF),
  Color(0xFFFF00FF),
  Color(0xFFFF0000),
];

const _swatches = <(String, double)>[
  ('Red', 0),
  ('Orange', 25),
  ('Amber', 40),
  ('Yellow', 60),
  ('Green', 120),
  ('Teal', 170),
  ('Cyan', 190),
  ('Blue', 230),
  ('Purple', 275),
  ('Pink', 320),
];

class LightsScreen extends StatefulWidget {
  const LightsScreen({super.key, required this.c});
  final HomeController c;

  @override
  State<LightsScreen> createState() => _LightsScreenState();
}

class _LightsScreenState extends State<LightsScreen> {
  // Local values while a bar is being dragged.
  double? _bri, _temp, _hue;
  double? _wBri, _wHue, _wSat, _wSpeed, _wInt;

  /// The mode the user just asked for, shown at once; cleared when the bulb reports the same.
  bool? _forceColour;

  HomeController get c => widget.c;

  Future<void> _bulb(String what, Map<String, Object?> dps) =>
      runAction(context, c, what, () => c.cfg.bulb().setDps(dps));

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) => ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          Text('Lights', style: Theme.of(context).textTheme.headlineSmall),
          const SectionTitle('Room light'),
          _bulbCard(context),
          const SectionTitle('WLED strip'),
          ..._wledCards(context),
          const SectionTitle('Shutdown look'),
          _looksCard(context),
        ],
      ),
    );
  }

  // ------------------------------------------------------------ room light
  Widget _bulbCard(BuildContext context) {
    final b = c.bulb;
    if (b == null) {
      return const Card(
        child: Padding(
          padding: EdgeInsets.all(16),
          child: Text('The bulb does not answer. Its wall switch may be off.'),
        ),
      );
    }
    if (_forceColour != null && _forceColour == b.colourMode)
      _forceColour = null;
    final colour = _forceColour ?? b.colourMode;
    final parsed =
        parseTuyaColour(b.colourHex) ?? (h: 0.0, s: 1000.0, v: 1000.0);
    final level = colour
        ? parsed.v
        : b.brightness.toDouble(); // brightness bar follows the active mode
    final bri = _bri ?? level;
    final temp = _temp ?? (c.bulbTemp ?? 500).toDouble();
    final hue = _hue ?? parsed.h;
    final sat = parsed.s < 300 ? 1000.0 : parsed.s;

    final Color now = colour
        ? _hsv(hue, sat, bri)
        : Color.lerp(
            Color.lerp(
              const Color(0xFFFFB44D),
              const Color(0xFFFFF1DC),
              (temp / 500).clamp(0, 1),
            ),
            const Color(0xFFD6E8FF),
            ((temp - 500) / 500).clamp(0, 1),
          )!;
    final nowText = colour
        ? 'Colour, ${(bri / 10).round()}%'
        : 'White, ${temp < 350
              ? 'warm'
              : temp > 650
              ? 'cool'
              : 'neutral'}, ${(bri / 10).round()}%';

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(child: Text('Power')),
                PendingSwitch(
                  value: b.on,
                  enabled: !c.sceneRunning,
                  onChanged: (v) => c.confirmSwitch(
                    'bulb',
                    'Room light ${v ? 'on' : 'off'}',
                    () => c.cfg.bulb().setDps({'20': v}),
                    () => c.bulbOn == v,
                  ),
                ),
              ],
            ),
            Row(
              children: [
                const Text('Now'),
                const Spacer(),
                Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    color: now,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: Theme.of(context).colorScheme.outline,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(nowText, style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
            const SizedBox(height: 8),
            const Text('Brightness'),
            GradientSlider(
              value: bri,
              min: 10,
              max: 1000,
              colors: const [Color(0xFF333333), Color(0xFFFFFFFF)],
              onChanged: (v) => setState(() => _bri = v),
              onChangeEnd: (v) async {
                if (colour) {
                  await _bulb('Brightness', {
                    '20': true,
                    '21': 'colour',
                    '24': tuyaColour(hue, sat, v),
                  });
                } else {
                  await _bulb('Brightness', {
                    '20': true,
                    '21': 'white',
                    '22': v.round(),
                  });
                }
                if (mounted) setState(() => _bri = null);
              },
            ),
            const Text('Warm to cool'),
            GradientSlider(
              value: temp,
              min: 0,
              max: 1000,
              colors: const [
                Color(0xFFFFB44D),
                Color(0xFFFFF1DC),
                Color(0xFFD6E8FF),
              ],
              onChanged: (v) => setState(() => _temp = v),
              onChangeEnd: (v) async {
                _forceColour = false;
                await _bulb('Warmth', {
                  '20': true,
                  '21': 'white',
                  '22': (colour ? b.brightness : bri).round(),
                  '23': v.round(),
                });
                if (mounted) setState(() => _temp = null);
              },
            ),
            const Text('Colour'),
            GradientSlider(
              value: hue,
              min: 0,
              max: 360,
              colors: _hueColours,
              onChanged: (v) => setState(() => _hue = v),
              onChangeEnd: (v) async {
                _forceColour = true;
                await _bulb('Colour', {
                  '20': true,
                  '21': 'colour',
                  '24': tuyaColour(
                    v,
                    sat,
                    colour
                        ? bri
                        : (b.brightness < 300 ? 700 : b.brightness.toDouble()),
                  ),
                });
                if (mounted) setState(() => _hue = null);
              },
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _preset('Night', 0, 60),
                _preset('Relax', 100, 450),
                _preset('Warm', 0, 700),
                _preset('Reading', 600, 900),
                _preset('Daylight', 1000, 1000),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final s in _swatches)
                  GestureDetector(
                    onTap: () {
                      _forceColour = true;
                      _bulb(s.$1, {
                        '20': true,
                        '21': 'colour',
                        '24': tuyaColour(s.$2, 1000, colour ? bri : 700),
                      });
                    },
                    child: CircleAvatar(
                      radius: 13,
                      backgroundColor: _hsv(s.$2, 1000, 1000),
                    ),
                  ),
                for (final hex in c.colourFavourites)
                  GestureDetector(
                    onTap: () {
                      final p = parseTuyaColour(hex)!;
                      _forceColour = true;
                      _bulb('Colour', {
                        '20': true,
                        '21': 'colour',
                        '24': tuyaColour(p.h, p.s, p.v),
                      });
                    },
                    onLongPress: () {
                      c.colourFavourites.remove(hex);
                      c.saveFavourites();
                    },
                    child: Builder(
                      builder: (_) {
                        final p = parseTuyaColour(hex)!;
                        return Container(
                          width: 26,
                          height: 26,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: _hsv(p.h, p.s, p.v),
                            border: Border.all(
                              color: Theme.of(context).colorScheme.primary,
                              width: 2,
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                if (colour)
                  GestureDetector(
                    onTap: () {
                      final hex = tuyaColour(hue, sat, bri);
                      if (!c.colourFavourites.contains(hex)) {
                        c.colourFavourites.add(hex);
                        c.saveFavourites();
                      }
                    },
                    child: Container(
                      width: 26,
                      height: 26,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: Theme.of(context).colorScheme.outline,
                        ),
                      ),
                      child: const Icon(Icons.add, size: 16),
                    ),
                  ),
              ],
            ),
            if (c.colourFavourites.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  'Ringed colours are yours. Long-press one to remove it.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _preset(String label, int temp, int bri) => ActionChip(
    label: Text(label),
    onPressed: () {
      _forceColour = false;
      _bulb(label, {'20': true, '21': 'white', '22': bri, '23': temp});
    },
  );

  // ------------------------------------------------------------------ WLED
  List<Widget> _wledCards(BuildContext context) {
    final w = c.wled;
    if (c.wledPowerOn == false) {
      return [
        Card(
          child: ListTile(
            leading: const Icon(Icons.power_off_outlined),
            title: const Text('The strip has no power'),
            subtitle: const Text('Its smart switch channel is off.'),
            trailing: PendingSwitch(
              value: false,
              onChanged: (v) => c.confirmSwitch(
                'gang',
                'WLED power on',
                () => c.cfg.gang().setSwitch(true, dp: HomeConfig.gangWled),
                () => c.wledPowerOn == true,
              ),
            ),
          ),
        ),
      ];
    }
    if (w == null) {
      return [
        const Card(
          child: Padding(
            padding: EdgeInsets.all(16),
            child: Text('WLED is not answering. It may still be starting.'),
          ),
        ),
      ];
    }
    final bri = _wBri ?? w.brightness.toDouble();
    final speed = _wSpeed ?? w.speed.toDouble();
    final intensity = _wInt ?? w.intensity.toDouble();
    final hsv = HSVColor.fromColor(
      Color.fromARGB(255, w.color[0], w.color[1], w.color[2]),
    );
    final hue = _wHue ?? hsv.hue;
    final sat = _wSat ?? hsv.saturation * 1000;
    final fxName = w.effect < c.wledEffects.length
        ? c.wledEffects[w.effect]
        : 'Effect ${w.effect}';
    final palName = w.palette < c.wledPalettes.length
        ? c.wledPalettes[w.palette]
        : 'Palette ${w.palette}';

    Future<void> setSolid({double? h, double? s}) async {
      final col = _hsv(h ?? hue, s ?? sat, 1000).toARGB32();
      await runAction(
        context,
        c,
        'WLED colour',
        () => c.cfg.wled().setColor(
          (col >> 16) & 0xFF,
          (col >> 8) & 0xFF,
          col & 0xFF,
        ),
      );
      if (mounted) setState(() => _wHue = _wSat = null);
    }

    return [
      Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Expanded(child: Text('Lit')),
                  PendingSwitch(
                    value: w.on,
                    onChanged: (v) => c.confirmSwitch(
                      'wled',
                      'WLED ${v ? 'on' : 'off'}',
                      () => c.cfg.wled().setPower(v),
                      () => c.wled?.on == v,
                    ),
                  ),
                ],
              ),
              const Text('Brightness'),
              Slider(
                value: bri.clamp(1, 255),
                min: 1,
                max: 255,
                onChanged: w.on ? (v) => setState(() => _wBri = v) : null,
                onChangeEnd: (v) async {
                  await runAction(
                    context,
                    c,
                    'WLED brightness',
                    () => c.cfg.wled().setBrightness(v.round()),
                  );
                  if (mounted) setState(() => _wBri = null);
                },
              ),
              const Text('Colour (solid)'),
              GradientSlider(
                value: hue,
                min: 0,
                max: 360,
                colors: _hueColours,
                onChanged: (v) => setState(() => _wHue = v),
                onChangeEnd: (v) => setSolid(h: v),
              ),
              const Text('Saturation'),
              GradientSlider(
                value: sat,
                min: 0,
                max: 1000,
                colors: [Colors.white, _hsv(hue, 1000, 1000)],
                onChanged: (v) => setState(() => _wSat = v),
                onChangeEnd: (v) => setSolid(s: v),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Effect'),
                subtitle: Text(fxName),
                trailing: const Icon(Icons.chevron_right),
                onTap: c.wledEffects.isEmpty
                    ? null
                    : () async {
                        final i = await pickFromList(
                          context,
                          'effects',
                          c.wledEffects,
                          selected: w.effect,
                        );
                        if (i != null && context.mounted)
                          await runAction(
                            context,
                            c,
                            'WLED effect',
                            () => c.cfg.wled().setEffect(i),
                          );
                      },
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Palette'),
                subtitle: Text(palName),
                trailing: const Icon(Icons.chevron_right),
                onTap: c.wledPalettes.isEmpty
                    ? null
                    : () async {
                        final i = await pickFromList(
                          context,
                          'palettes',
                          c.wledPalettes,
                          selected: w.palette,
                        );
                        if (i != null && context.mounted)
                          await runAction(
                            context,
                            c,
                            'WLED palette',
                            () => c.cfg.wled().setPalette(i),
                          );
                      },
              ),
              const Text('Speed'),
              Slider(
                value: speed.clamp(0, 255),
                min: 0,
                max: 255,
                onChanged: (v) => setState(() => _wSpeed = v),
                onChangeEnd: (v) async {
                  await runAction(
                    context,
                    c,
                    'WLED speed',
                    () => c.cfg.wled().setSpeed(v.round()),
                  );
                  if (mounted) setState(() => _wSpeed = null);
                },
              ),
              const Text('Intensity'),
              Slider(
                value: intensity.clamp(0, 255),
                min: 0,
                max: 255,
                onChanged: (v) => setState(() => _wInt = v),
                onChangeEnd: (v) async {
                  await runAction(
                    context,
                    c,
                    'WLED intensity',
                    () => c.cfg.wled().setIntensity(v.round()),
                  );
                  if (mounted) setState(() => _wInt = null);
                },
              ),
            ],
          ),
        ),
      ),
      if (c.wledPresets.isNotEmpty) ...[
        const SizedBox(height: 4),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final e in c.wledPresets.entries)
              ActionChip(
                label: Text(e.value),
                onPressed: () => runAction(
                  context,
                  c,
                  'Preset ${e.value}',
                  () => c.cfg.wled().applyPreset(e.key),
                ),
              ),
          ],
        ),
      ],
    ];
  }

  // ----------------------------------------------------------------- looks
  Widget _looksCard(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Each shutdown puts WLED in one of these looks. Tap to include or leave one out.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                for (final m in const [
                  ('random', 'Random'),
                  ('cycle', 'In order'),
                  ('same', 'Same every time'),
                ])
                  ChoiceChip(
                    label: Text(m.$2),
                    selected: c.lookMode == m.$1,
                    onSelected: (_) {
                      c.lookMode = m.$1;
                      c.saveLooks();
                    },
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final l in c.looks)
                  GestureDetector(
                    onLongPress: l.custom
                        ? () => _deleteLook(context, l)
                        : null,
                    child: FilterChip(
                      label: Text(l.name),
                      selected: l.on,
                      onSelected: (v) {
                        l.on = v;
                        c.saveLooks();
                      },
                    ),
                  ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'Long-press a look you made to delete it.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _createLook(context),
                    icon: const Icon(Icons.add),
                    label: const Text('Create a look'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    onPressed: c.wled == null
                        ? null
                        : () async {
                            final l = c.pickLook();
                            if (l == null) return;
                            await runAction(
                              context,
                              c,
                              'Preview ${l.name}',
                              () => c.previewLook(l),
                            );
                            if (context.mounted)
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text('WLED is showing ${l.name}'),
                                ),
                              );
                          },
                    child: const Text('Preview one'),
                  ),
                ),
              ],
            ),
            if (c.lookHistory.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  'Last shutdowns: ${c.lookHistory.join(', ')}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            if (c.lookMode == 'random')
              Text(
                'Random never repeats last night\'s look.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _deleteLook(BuildContext context, Look l) async {
    final ok = await confirm(
      context,
      'Delete ${l.name}?',
      'This look will be removed.',
      yes: 'Delete',
    );
    if (!ok) return;
    c.looks.remove(l);
    c.saveLooks();
  }

  Future<void> _createLook(BuildContext context) async {
    final name = TextEditingController();
    var fx = c.wled?.effect ?? 0;
    var pal = c.wled?.palette ?? 0;
    var speed = (c.wled?.speed ?? 128).toDouble();
    var inten = (c.wled?.intensity ?? 128).toDouble();
    var bri = (c.wled?.brightness ?? 110).toDouble();
    String? error;
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: const Text('Create a look'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: name,
                  decoration: InputDecoration(
                    labelText: 'Name',
                    errorText: error,
                  ),
                  onChanged: (_) => setS(() => error = null),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Effect'),
                  subtitle: Text(
                    fx < c.wledEffects.length
                        ? c.wledEffects[fx]
                        : 'Effect $fx',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: c.wledEffects.isEmpty
                      ? null
                      : () async {
                          final i = await pickFromList(
                            ctx,
                            'effects',
                            c.wledEffects,
                            selected: fx,
                          );
                          if (i != null) setS(() => fx = i);
                        },
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Palette'),
                  subtitle: Text(
                    pal < c.wledPalettes.length
                        ? c.wledPalettes[pal]
                        : 'Palette $pal',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: c.wledPalettes.isEmpty
                      ? null
                      : () async {
                          final i = await pickFromList(
                            ctx,
                            'palettes',
                            c.wledPalettes,
                            selected: pal,
                          );
                          if (i != null) setS(() => pal = i);
                        },
                ),
                const Text('Speed'),
                Slider(
                  value: speed,
                  min: 0,
                  max: 255,
                  onChanged: (v) => setS(() => speed = v),
                ),
                const Text('Intensity'),
                Slider(
                  value: inten,
                  min: 0,
                  max: 255,
                  onChanged: (v) => setS(() => inten = v),
                ),
                const Text('Brightness'),
                Slider(
                  value: bri,
                  min: 1,
                  max: 255,
                  onChanged: (v) => setS(() => bri = v),
                ),
                TextButton(
                  onPressed: c.wled == null
                      ? null
                      : () => setS(() {
                          fx = c.wled!.effect;
                          pal = c.wled!.palette;
                          speed = c.wled!.speed.toDouble();
                          inten = c.wled!.intensity.toDouble();
                          bri = c.wled!.brightness.toDouble();
                        }),
                  child: const Text('Copy what WLED shows now'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                final n = name.text.trim();
                if (n.isEmpty) {
                  setS(() => error = 'Enter a name first');
                  return;
                }
                if (c.looks.any(
                  (l) => l.name.toLowerCase() == n.toLowerCase(),
                )) {
                  setS(() => error = 'A look with that name exists');
                  return;
                }
                Navigator.pop(ctx, true);
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (saved == true) {
      c.looks.add(
        Look(
          WledTheme(
            name.text.trim(),
            fx,
            pal,
            speed: speed.round(),
            intensity: inten.round(),
            brightness: bri.round(),
          ),
          custom: true,
        ),
      );
      await c.saveLooks();
    }
    name.dispose();
  }
}

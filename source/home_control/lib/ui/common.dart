import 'package:flutter/material.dart';

import '../core/controller.dart';

/// Shows a snackbar with the error from a quick action, if there was one.
Future<void> runAction(
  BuildContext context,
  HomeController c,
  String what,
  Future<void> Function() f,
) async {
  final err = await c.act(what, f);
  if (err != null && context.mounted) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(err), duration: const Duration(seconds: 5)),
      );
  }
}

/// Same, for buttons that must feel instant (no wait, no refresh).
Future<void> runQuick(
  BuildContext context,
  HomeController c,
  String what,
  Future<void> Function() f,
) async {
  final err = await c.quick(what, f);
  if (err != null && context.mounted) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text(err), duration: const Duration(seconds: 4)),
      );
  }
}

Future<bool> confirm(
  BuildContext context,
  String title,
  String body, {
  String yes = 'Do it',
}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(yes),
        ),
      ],
    ),
  );
  return r ?? false;
}

/// "12 s ago" style text for how long ago a device last answered; null if fresh enough.
String? staleNote(HomeController c, String key, {int after = 25}) {
  final a = c.ageOf(key);
  if (a == null) return 'never answered since the app started';
  if (a < after) return null;
  return a < 120
      ? 'last answered ${a}s ago'
      : 'last answered ${a ~/ 60} min ago';
}

/// Searchable list in a bottom sheet. Returns the chosen index, or null.
Future<int?> pickFromList(
  BuildContext context,
  String title,
  List<String> items, {
  int? selected,
}) {
  return showModalBottomSheet<int>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) {
      var filter = '';
      return StatefulBuilder(
        builder: (ctx, setState) {
          final shown = [
            for (var i = 0; i < items.length; i++)
              if (items[i].toLowerCase().contains(filter)) i,
          ];
          return SizedBox(
            height: MediaQuery.of(ctx).size.height * 0.75,
            child: Column(
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: TextField(
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search),
                      hintText: 'Search $title',
                      border: const OutlineInputBorder(),
                    ),
                    onChanged: (v) => setState(() => filter = v.toLowerCase()),
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    itemCount: shown.length,
                    itemBuilder: (_, k) => ListTile(
                      dense: true,
                      title: Text(items[shown[k]]),
                      trailing: shown[k] == selected
                          ? const Icon(Icons.check)
                          : null,
                      onTap: () => Navigator.pop(ctx, shown[k]),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      );
    },
  );
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
    child: Text(
      text,
      style: Theme.of(context).textTheme.titleSmall
          ?.copyWith(color: Theme.of(context).colorScheme.primary),
    ),
  );
}

/// Small status tile: icon, title, state line, optional extra line and trailing control.
class StatusTile extends StatelessWidget {
  const StatusTile({
    super.key,
    required this.icon,
    required this.title,
    required this.state,
    this.detail,
    this.good,
    this.trailing,
    this.onTap,
    this.dot = true,
  });

  /// Whether to draw the small status dot (only the Home list uses it).
  final bool dot;

  final IconData icon;
  final String title;
  final String state;
  final String? detail;

  /// true = green dot, false = red dot, null = grey (unknown / off)
  final bool? good;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dotColor = good == null
        ? cs.outline
        : (good! ? Colors.green : cs.error);
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        onTap: onTap,
        leading: Stack(
          clipBehavior: Clip.none,
          children: [
            Icon(icon, size: 28),
            if (dot)
              Positioned(
                right: -3,
                bottom: -3,
                child: Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    color: dotColor,
                    shape: BoxShape.circle,
                    border: Border.all(color: cs.surface, width: 1.5),
                  ),
                ),
              ),
          ],
        ),
        title: Text(title),
        subtitle: detail == null
            ? Text(state)
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(state),
                  Text(detail!, style: Theme.of(context).textTheme.bodySmall),
                ],
              ),
        trailing: trailing,
        isThreeLine: detail != null,
      ),
    );
  }
}

/// A slider drawn over a coloured gradient (hue, saturation, warmth).
class GradientSlider extends StatelessWidget {
  const GradientSlider({
    super.key,
    required this.value,
    required this.min,
    required this.max,
    required this.colors,
    required this.onChanged,
    required this.onChangeEnd,
    this.enabled = true,
  });

  final double value;
  final double min;
  final double max;
  final List<Color> colors;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return Stack(
      alignment: Alignment.center,
      children: [
        Container(
          height: 10,
          margin: const EdgeInsets.symmetric(horizontal: 24),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(5),
            gradient: LinearGradient(colors: colors),
          ),
        ),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 10,
            activeTrackColor: Colors.transparent,
            inactiveTrackColor: Colors.transparent,
            thumbColor: Colors.white,
            overlayColor: Colors.white24,
          ),
          child: Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            onChanged: enabled ? onChanged : null,
            onChangeEnd: enabled ? onChangeEnd : null,
          ),
        ),
      ],
    );
  }
}

/// A switch that shows a spinner until the device has confirmed the change.
/// [onChanged] returns true when the device confirmed; false makes the switch go back and says so.
class PendingSwitch extends StatefulWidget {
  const PendingSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.enabled = true,
  });

  final bool value;
  final bool enabled;
  final Future<bool> Function(bool desired) onChanged;

  @override
  State<PendingSwitch> createState() => _PendingSwitchState();
}

class _PendingSwitchState extends State<PendingSwitch> {
  bool _busy = false;

  Future<void> _go(bool v) async {
    setState(() => _busy = true);
    var ok = false;
    try {
      ok = await widget.onChanged(v);
    } catch (_) {}
    if (!mounted) return;
    setState(() => _busy = false);
    if (!ok) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text(
              'The device did not confirm the change. Check the log in Settings.',
            ),
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_busy) {
      return const SizedBox(
        width: 52,
        height: 40,
        child: Center(
          child: SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2.5),
          ),
        ),
      );
    }
    return Switch(value: widget.value, onChanged: widget.enabled ? _go : null);
  }
}

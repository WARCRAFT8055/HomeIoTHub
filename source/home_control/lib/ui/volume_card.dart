import 'dart:async';

import 'package:flutter/material.dart';

import '../core/controller.dart';
import 'common.dart';

/// The Denon volume in dB: minus, a slider, plus. Used on the Sound and TV tabs.
/// The Denon only takes volume commands while it is switched on, so when it is not, the card is
/// greyed and (with [explain]) says why.
class VolumeCard extends StatefulWidget {
  const VolumeCard({
    super.key,
    required this.c,
    this.explain = false,
    this.showMute = false,
  });
  final HomeController c;
  final bool explain;
  final bool showMute;

  @override
  State<VolumeCard> createState() => _VolumeCardState();
}

class _VolumeCardState extends State<VolumeCard> {
  double? _dragDb;
  HomeController get c => widget.c;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final d = c.denon;
        final on = d?.isOn == true;
        final maxDb = (d?.volumeMaxDb ?? 0).clamp(-80.0, 0.0);
        final db = (_dragDb ?? d?.volumeDb ?? -80).clamp(-80.0, maxDb);
        String? why;
        if (!on && widget.explain) {
          why = c.avrPlugOn == false
              ? 'The AVR plug is off. Volume works once the Denon is on (Sound tab, AVR button).'
              : (d == null
                    ? 'The Denon is not answering.'
                    : 'The Denon is in standby. Volume works once it is on (Sound tab, AVR button).');
        }
        return Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 8, 2),
            child: Column(
              children: [
                Text(
                  d == null ? '- dB' : '${db.toStringAsFixed(1)} dB',
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                Row(
                  children: [
                    _StepButton(
                      icon: Icons.remove,
                      enabled: on,
                      onStep: () => c.volumeStep(-1),
                    ),
                    Expanded(
                      child: Slider(
                        value: db,
                        min: -80,
                        max: maxDb,
                        divisions: ((maxDb + 80) * 2).round().clamp(1, 1000),
                        // Live: the AVR follows the finger while it moves (no wait for release).
                        onChanged: on
                            ? (v) {
                                setState(() => _dragDb = v);
                                c.volumeLive(v);
                              }
                            : null,
                        onChangeEnd: (v) {
                          c.volumeLiveEnd(v);
                          setState(() => _dragDb = null);
                        },
                      ),
                    ),
                    _StepButton(
                      icon: Icons.add,
                      enabled: on && db + 0.5 <= maxDb,
                      onStep: () => c.volumeStep(1),
                    ),
                    if (widget.showMute) ...[
                      const SizedBox(width: 4),
                      IconButton.filledTonal(
                        onPressed: on
                            ? () => runAction(
                                context,
                                c,
                                'Mute',
                                () =>
                                    c.cfg.denon().setMute(!(d?.mute ?? false)),
                              )
                            : null,
                        icon: Icon(
                          (d?.mute ?? false)
                              ? Icons.volume_off
                              : Icons.volume_mute,
                        ),
                      ),
                    ],
                  ],
                ),
                if (why != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                    child: Text(
                      why,
                      style: Theme.of(context).textTheme.bodySmall,
                      textAlign: TextAlign.center,
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// A volume step button that reacts the moment the finger touches it (not when it lifts) and keeps
/// stepping while it is held: one step at once, then about 8 per second after a short pause.
class _StepButton extends StatefulWidget {
  const _StepButton({
    required this.icon,
    required this.enabled,
    required this.onStep,
  });
  final IconData icon;
  final bool enabled;
  final VoidCallback onStep;

  @override
  State<_StepButton> createState() => _StepButtonState();
}

class _StepButtonState extends State<_StepButton> {
  Timer? _delay;
  Timer? _repeat;

  void _down(PointerDownEvent _) {
    if (!widget.enabled) return;
    widget.onStep();
    _delay = Timer(const Duration(milliseconds: 380), () {
      _repeat = Timer.periodic(
        const Duration(milliseconds: 120),
        (_) => widget.onStep(),
      );
    });
  }

  void _stop([PointerEvent? _]) {
    _delay?.cancel();
    _repeat?.cancel();
    _delay = _repeat = null;
  }

  @override
  void didUpdateWidget(_StepButton old) {
    super.didUpdateWidget(old);
    if (!widget.enabled) _stop();
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: _down,
    onPointerUp: _stop,
    onPointerCancel: _stop,
    child: IconButton.filledTonal(
      // The press itself is handled by the Listener above; this keeps the button's look and ripple.
      onPressed: widget.enabled ? () {} : null,
      icon: Icon(widget.icon),
    ),
  );
}

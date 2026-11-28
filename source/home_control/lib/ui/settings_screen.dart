import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_log.dart';
import '../core/controller.dart';
import '../drivers/denon.dart';
import 'common.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.c, this.onKeepRunningChanged});
  final HomeController c;

  /// Called when the background switch changes, so the app can start or stop the service.
  final void Function(bool on)? onKeepRunningChanged;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _editing = false;

  @override
  Widget build(BuildContext context) {
    final c = widget.c;
    final cfg = c.cfg;
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) => ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          Text('Settings', style: Theme.of(context).textTheme.headlineSmall),
          const SectionTitle('Wake scene'),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        _editing ? Icons.lock_open : Icons.lock_outline,
                        size: 18,
                      ),
                      const SizedBox(width: 6),
                      Text(_editing ? 'Editing' : 'Locked'),
                      const Spacer(),
                      OutlinedButton(
                        onPressed: () => setState(() => _editing = !_editing),
                        child: Text(_editing ? 'Done' : 'Edit'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  _step(
                    '1',
                    'Room light fades out (${cfg.wakeFadeSeconds} s)',
                    'bulb',
                    cfg.bulbHost,
                    (v) => cfg.bulbHost = v,
                  ),
                  _step(
                    '2',
                    'AVR plug on',
                    'plug',
                    cfg.avrPlugHost,
                    (v) => cfg.avrPlugHost = v,
                  ),
                  _step(
                    '3',
                    'Denon power on',
                    'denon',
                    cfg.denonHost,
                    (v) => cfg.denonHost = v,
                  ),
                  _step(
                    '4',
                    'Ask: wake the PC?  Yes: Wake-on-LAN, PC input.  No: MI input',
                    'pc',
                    cfg.pcHost,
                    (v) => cfg.pcHost = v,
                  ),
                  _step(
                    '5',
                    'Projector (watch only)',
                    'projector',
                    cfg.projectorHost,
                    (v) => cfg.projectorHost = v,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'The PC and MI inputs are found by their names on the AVR. Rename an input there and Wake follows. If no input has that name, the saved input below is used.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  if (_editing) ...[
                    const SizedBox(height: 8),
                    _inputPicker(
                      context,
                      'Saved PC input (used only if no input is named PC)',
                      cfg.pcInput,
                      (v) => cfg.pcInput = v,
                    ),
                    const SizedBox(height: 8),
                    _inputPicker(
                      context,
                      'Saved MI input (used only if no input is named MI)',
                      cfg.miInput,
                      (v) => cfg.miInput = v,
                    ),
                    const SizedBox(height: 8),
                    Text('Room light fades out over ${cfg.wakeFadeSeconds} s'),
                    Slider(
                      value: cfg.wakeFadeSeconds.toDouble(),
                      min: 30,
                      max: 180,
                      divisions: 15,
                      onChanged: (v) =>
                          setState(() => cfg.wakeFadeSeconds = v.round()),
                      onChangeEnd: (_) => c.saveSettings(),
                    ),
                    _HostField(
                      label: 'PC MAC address',
                      value: cfg.pcMac,
                      onSave: (v) => _save(() => cfg.pcMac = v),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SectionTitle('Shutdown scene'),
          Card(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Room light comes up over ${(cfg.shutdownFadeSeconds / 60).toStringAsFixed(1)} min',
                      ),
                      Slider(
                        value: cfg.shutdownFadeSeconds.toDouble(),
                        min: 60,
                        max: 360,
                        divisions: 20,
                        onChanged: (v) =>
                            setState(() => cfg.shutdownFadeSeconds = v.round()),
                        onChangeEnd: (_) => c.saveSettings(),
                      ),
                      Text(
                        'Starts at ${cfg.shutdownStartPercent}% (as low as the bulb goes is 1%)',
                      ),
                      Slider(
                        value: cfg.shutdownStartPercent.toDouble(),
                        min: 1,
                        max: 25,
                        divisions: 24,
                        onChanged: (v) => setState(
                          () => cfg.shutdownStartPercent = v.round(),
                        ),
                        onChangeEnd: (_) => c.saveSettings(),
                      ),
                      Text('...to ${cfg.shutdownLightPercent}% brightness'),
                      Slider(
                        value: cfg.shutdownLightPercent.toDouble(),
                        min: 30,
                        max: 100,
                        divisions: 14,
                        onChanged: (v) => setState(
                          () => cfg.shutdownLightPercent = v.round(),
                        ),
                        onChangeEnd: (_) => c.saveSettings(),
                      ),
                    ],
                  ),
                ),
                SwitchListTile(
                  title: const Text(
                    'Turn the projector off with its power key',
                  ),
                  subtitle: const Text(
                    'Reads the status first, presses twice, verifies, never retries. Off: the projector\'s own no-signal timer does it.',
                  ),
                  value: cfg.projectorOffByKey,
                  onChanged: (v) {
                    setState(() => cfg.projectorOffByKey = v);
                    c.saveSettings();
                  },
                ),
                ListTile(
                  title: Text(
                    'AVR standby limit: ${cfg.standbyWattsLimit.toStringAsFixed(0)} W',
                  ),
                  subtitle: Slider(
                    value: cfg.standbyWattsLimit,
                    min: 3,
                    max: 20,
                    divisions: 17,
                    onChanged: (v) => setState(() => cfg.standbyWattsLimit = v),
                    onChangeEnd: (_) => c.saveSettings(),
                  ),
                ),
              ],
            ),
          ),
          const SectionTitle('Background'),
          Card(
            child: SwitchListTile(
              title: const Text('Keep running in the background'),
              subtitle: const Text(
                'Scenes finish and devices stay connected with the screen off. Android shows a notification while this is on and the app uses a little more battery.',
              ),
              value: c.keepRunning,
              onChanged: (v) {
                c.keepRunning = v;
                c.saveSettings();
                widget.onKeepRunningChanged?.call(v);
              },
            ),
          ),
          const SectionTitle('Other devices'),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                children: [
                  _fixed('WLED strip', cfg.wledHost, _status(c, 'wled')),
                  _fixed(
                    '2-gang switch (stereo, WLED power)',
                    cfg.gangHost,
                    _status(c, 'gang'),
                  ),
                  _fixed(
                    'Mi box',
                    c.tvHost.isEmpty ? 'not paired' : c.tvHost,
                    c.tvPaired ? 'paired' : 'pair it on the TV tab',
                  ),
                ],
              ),
            ),
          ),
          const SectionTitle('PC helper'),
          Card(
            child: ListTile(
              leading: Icon(
                c.pcAgent != null
                    ? Icons.check_circle_outline
                    : Icons.help_outline,
                color: c.pcAgent != null ? Colors.green : null,
              ),
              title: Text(c.pcAgent != null ? 'Answering' : 'Not answering'),
              subtitle: const Text(
                'Small program on the PC: lets the app shut it down and see the sign-in screen. Install steps are in pc-agent/README.md.',
              ),
            ),
          ),
          const SectionTitle('Log'),
          _LogCard(),
          const SectionTitle('What is fixed and what is live'),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                'Live, read from the devices: on/off state, watts, volume, input names, effect and palette lists, projector readings.\n\n'
                'Fixed inside the app: the Tuya device IDs and local keys of the AVR plug, the 2-gang switch and the bulb, and which channel does what '
                '(channel 1 stereo, channel 2 WLED). IP addresses are editable.\n\n'
                'If you remove and re-add one of those devices in Smart Life, its local key changes and the app needs a rebuild with the new one.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _step(
    String n,
    String text,
    String key,
    String ip,
    void Function(String) set,
  ) {
    final age = widget.c.ageOf(key);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          SizedBox(width: 18, child: Text(n)),
          Expanded(child: Text(text)),
          const SizedBox(width: 8),
          if (_editing)
            SizedBox(
              width: 120,
              child: _HostField(
                label: '',
                value: ip,
                onSave: (v) => _save(() => set(v)),
                dense: true,
              ),
            )
          else
            Text(
              '$ip${age == null || age > 30 ? '  (no answer)' : ''}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
        ],
      ),
    );
  }

  /// A device that is not edited here: name, address and whether it answers.
  Widget _fixed(String name, String address, String status) => ListTile(
    dense: true,
    contentPadding: EdgeInsets.zero,
    title: Text(name),
    subtitle: Text(status),
    trailing: Text(address, style: Theme.of(context).textTheme.bodySmall),
  );

  String _status(HomeController c, String key) {
    final a = c.ageOf(key);
    if (a == null) return 'no answer yet';
    return a < 25
        ? 'answering'
        : 'last answered ${a < 120 ? '${a}s' : '${a ~/ 60} min'} ago';
  }

  void _save(void Function() apply) {
    apply();
    widget.c.saveSettings();
  }

  Widget _inputPicker(
    BuildContext context,
    String label,
    String current,
    void Function(String) set,
  ) {
    final c = widget.c;
    final items = [...c.inputs];
    if (!items.any((i) => i.code == current))
      items.add(DenonInput(current, current));
    return InputDecorator(
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          isDense: true,
          isExpanded: true,
          value: current,
          items: [
            for (final i in items)
              DropdownMenuItem(value: i.code, child: Text(i.label)),
          ],
          onChanged: (v) {
            if (v == null) return;
            setState(() => set(v));
            c.saveSettings();
          },
        ),
      ),
    );
  }
}

class _HostField extends StatefulWidget {
  const _HostField({
    required this.label,
    required this.value,
    required this.onSave,
    this.status,
    this.hint,
    this.dense = false,
  });
  final String label;
  final String value;
  final String? status;
  final String? hint;
  final bool dense;
  final ValueChanged<String> onSave;

  @override
  State<_HostField> createState() => _HostFieldState();
}

class _HostFieldState extends State<_HostField> {
  late final TextEditingController _ctl = TextEditingController(
    text: widget.value,
  );

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.symmetric(vertical: widget.dense ? 0 : 4),
      child: TextField(
        controller: _ctl,
        decoration: InputDecoration(
          labelText: widget.label.isEmpty ? null : widget.label,
          hintText: widget.hint,
          helperText: widget.status,
          isDense: true,
        ),
        onSubmitted: (v) => widget.onSave(v.trim()),
        onTapOutside: (_) {
          if (_ctl.text.trim() != widget.value) widget.onSave(_ctl.text.trim());
        },
      ),
    );
  }
}

/// The detailed log: every device call with its timing and every scene step.
class _LogCard extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppLog.I,
      builder: (context, _) {
        final lines = AppLog.I.lines;
        final shown = lines.length > 300
            ? lines.sublist(lines.length - 300)
            : lines;
        return Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      '${lines.length} lines',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const Spacer(),
                    TextButton(
                      onPressed: () async {
                        await Clipboard.setData(
                          ClipboardData(text: AppLog.I.text),
                        );
                        if (context.mounted)
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Log copied. Paste it into the chat.',
                              ),
                            ),
                          );
                      },
                      child: const Text('Copy all'),
                    ),
                    TextButton(
                      onPressed: AppLog.I.clear,
                      child: const Text('Clear'),
                    ),
                  ],
                ),
                if (shown.isEmpty) const Text('Nothing yet.'),
                for (final l in shown.reversed)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 1),
                    child: Text(
                      l,
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 11,
                        color:
                            l.contains('FAILED') ||
                                l.contains('TIMED OUT') ||
                                l.contains('ERROR')
                            ? Theme.of(context).colorScheme.error
                            : Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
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

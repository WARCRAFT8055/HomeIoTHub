import 'package:flutter/material.dart';

import '../core/controller.dart';
import '../drivers/tv_discovery.dart';
import '../drivers/tv_remote.dart';
import 'common.dart';

/// Mi box remote: power on top, Back left and Home right, the d-pad, and volume left and right.
/// Volume keys go to the Denon, because the box has no volume of its own.
class TvScreen extends StatefulWidget {
  const TvScreen({super.key, required this.c});
  final HomeController c;

  @override
  State<TvScreen> createState() => _TvScreenState();
}

class _TvScreenState extends State<TvScreen> {
  final _ip = TextEditingController();
  bool _pairing = false;
  bool _scanning = false;
  List<FoundTv>? _found;
  bool _manual = false;

  Future<void> _scan() async {
    setState(() {
      _scanning = true;
      _found = null;
    });
    final r = await scanTvs(
      subnet: c.cfg.broadcast.split('.').take(3).join('.'),
      skipHosts: {
        c.cfg.denonHost,
        c.cfg.projectorHost,
        c.cfg.wledHost,
        c.cfg.pcHost,
        c.cfg.avrPlugHost,
        c.cfg.gangHost,
        c.cfg.bulbHost,
      },
    );
    if (mounted) {
      setState(() {
        _scanning = false;
        _found = r;
      });
    }
  }

  HomeController get c => widget.c;

  @override
  void initState() {
    super.initState();
    _ip.text = c.tvHost;
  }

  @override
  void dispose() {
    _ip.dispose();
    super.dispose();
  }

  Future<void> _pair() async {
    final host = _ip.text.trim();
    if (host.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter the Mi box IP address first')),
      );
      return;
    }
    c.tvHost = host;
    await c.saveSettings();
    setState(() => _pairing = true);
    TvPairing? p;
    try {
      p = await c.tvStartPairing();
    } catch (e) {
      if (mounted) {
        setState(() => _pairing = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not reach the Mi box: $e')),
        );
      }
      return;
    }
    if (!mounted) return;
    setState(() => _pairing = false);
    final code = TextEditingController();
    String? error;
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: const Text('Enter the code'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Look at the TV. It shows a 6 character code.'),
              const SizedBox(height: 8),
              TextField(
                controller: code,
                autofocus: true,
                textCapitalization: TextCapitalization.characters,
                maxLength: 6,
                decoration: InputDecoration(errorText: error),
                onChanged: (_) => setS(() => error = null),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                try {
                  await c.tvFinishPairing(p!, code.text);
                  if (ctx.mounted) Navigator.pop(ctx, true);
                } on TvException catch (e) {
                  setS(() => error = e.message);
                } catch (e) {
                  setS(() => error = '$e');
                }
              },
              child: const Text('Pair'),
            ),
          ],
        ),
      ),
    );
    if (ok != true) await p.close();
    code.dispose();
  }

  /// Wakes the box if it is asleep, otherwise puts it to sleep; says which it did.
  Future<void> _power() async {
    String? did;
    await runQuick(
      context,
      c,
      'Power',
      () async => did = await c.tvPower(
        confirmSleep: () => confirm(
          context,
          'Put the Mi box to sleep?',
          'In deep sleep its Wi-Fi is off, so this app cannot wake it. Only its own remote can.',
          yes: 'Sleep',
        ),
      ),
    );
    if (did != null && mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(switch (did) {
              'wake' => 'The box was asleep: waking it',
              'sleep' => 'Putting the box to sleep',
              'cancelled' => 'Left the box on',
              _ => 'Power key sent',
            }),
            duration: const Duration(seconds: 3),
          ),
        );
    }
  }

  Future<void> _key(int k, String what) =>
      runQuick(context, c, what, () => c.tvKey(k));

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) => ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          Text('Mi box', style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 8),
          if (!c.tvPaired) _pairCard(context) else _remote(context),
        ],
      ),
    );
  }

  Widget _pairCard(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Not paired yet'),
            const SizedBox(height: 4),
            Text(
              'Scan to find TVs on your Wi-Fi. The TV shows a code once; after that the app stays paired.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _scanning || _pairing ? null : _scan,
              icon: _scanning
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.search),
              label: Text(_scanning ? 'Scanning...' : 'Scan for TVs'),
            ),
            if (_found != null) ...[
              const SizedBox(height: 8),
              if (_found!.isEmpty)
                const Text(
                  'No TV answered. Switch the Mi box on (not deep standby) and scan again, or enter its address below.',
                ),
              for (final t in _found!)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    t.controllable ? Icons.tv : Icons.tv_off_outlined,
                  ),
                  title: Text(t.name),
                  subtitle: Text(
                    t.controllable
                        ? t.host
                        : '${t.host}  -  seen, but no remote for this kind yet',
                  ),
                  trailing: t.controllable
                      ? FilledButton.tonal(
                          onPressed: _pairing
                              ? null
                              : () {
                                  _ip.text = t.host;
                                  _pair();
                                },
                          child: const Text('Pair'),
                        )
                      : null,
                ),
            ],
            const SizedBox(height: 8),
            TextButton(
              onPressed: () => setState(() => _manual = !_manual),
              child: Text(
                _manual ? 'Hide the address field' : 'Enter an address instead',
              ),
            ),
            if (_manual) ...[
              TextField(
                controller: _ip,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'TV IP address',
                  hintText: '192.168.1.20',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 8),
              FilledButton(
                onPressed: _pairing ? null : _pair,
                child: _pairing
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Pair'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _remote(BuildContext context) {
    const panel = Color(0xFF43474C);
    const key = Color(0xFF202225);
    Widget btn(IconData icon, String label, VoidCallback f, {double w = 120}) =>
        SizedBox(
          width: w,
          height: 54,
          child: Material(
            color: key,
            borderRadius: BorderRadius.circular(10),
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: f,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, color: Colors.white, size: 22),
                  const SizedBox(width: 6),
                  Text(label, style: const TextStyle(color: Colors.white)),
                ],
              ),
            ),
          ),
        );
    Widget arrow(IconData icon, int k, String what, Alignment a) => Align(
      alignment: a,
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: InkResponse(
          onTap: () => _key(k, what),
          radius: 30,
          child: Icon(icon, color: Colors.white, size: 34),
        ),
      ),
    );
    return Column(
      children: [
        Row(
          children: [
            const Icon(
              Icons.check_circle_outline,
              size: 16,
              color: Colors.green,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                'Paired - ${c.tvHost}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            TextButton(onPressed: c.tvForget, child: const Text('Unpair')),
          ],
        ),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: panel,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            children: [
              // The TV volume, horizontal, at the top left of the box; power in the top right corner.
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Container(
                    decoration: BoxDecoration(
                      color: key,
                      borderRadius: BorderRadius.circular(30),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          onPressed: () =>
                              _key(TvKey.volumeDown, 'TV volume down'),
                          icon: const Icon(
                            Icons.volume_down,
                            color: Colors.white,
                          ),
                          tooltip: 'TV volume down',
                        ),
                        IconButton(
                          onPressed: () => _key(TvKey.mute, 'TV mute'),
                          icon: const Icon(
                            Icons.volume_off,
                            color: Colors.white,
                          ),
                          tooltip: 'TV mute',
                        ),
                        IconButton(
                          onPressed: () => _key(TvKey.volumeUp, 'TV volume up'),
                          icon: const Icon(
                            Icons.volume_up,
                            color: Colors.white,
                          ),
                          tooltip: 'TV volume up',
                        ),
                      ],
                    ),
                  ),
                  SizedBox(
                    width: 52,
                    height: 52,
                    child: Material(
                      color: const Color(0xFFC0392B),
                      shape: const CircleBorder(),
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: _power,
                        child: const Icon(
                          Icons.power_settings_new,
                          color: Colors.white,
                          size: 26,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: 230,
                height: 230,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Container(
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        color: key,
                      ),
                    ),
                    arrow(
                      Icons.keyboard_arrow_up,
                      TvKey.up,
                      'Up',
                      Alignment.topCenter,
                    ),
                    arrow(
                      Icons.keyboard_arrow_down,
                      TvKey.down,
                      'Down',
                      Alignment.bottomCenter,
                    ),
                    arrow(
                      Icons.keyboard_arrow_left,
                      TvKey.left,
                      'Left',
                      Alignment.centerLeft,
                    ),
                    arrow(
                      Icons.keyboard_arrow_right,
                      TvKey.right,
                      'Right',
                      Alignment.centerRight,
                    ),
                    SizedBox(
                      width: 88,
                      height: 88,
                      child: Material(
                        color: panel,
                        shape: const CircleBorder(),
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: () => _key(TvKey.center, 'OK'),
                          child: const Center(
                            child: Text(
                              'OK',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 16,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  btn(Icons.arrow_back, 'Back', () => _key(TvKey.back, 'Back')),
                  btn(
                    Icons.home_outlined,
                    'Home',
                    () => _key(TvKey.home, 'Home'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

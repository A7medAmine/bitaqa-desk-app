import 'package:flutter/material.dart';

import 'cards.dart';
import 'icons.dart';
import 'link.dart';
import 'settings.dart';
import 'theme.dart';
import 'words.dart';

const _title = TextStyle(fontSize: 22, fontWeight: FontWeight.w700, height: 1.2);

/// The PC, and what is open on it.
Future<void> showPc(BuildContext context, Link link, {required VoidCallback pair}) => showModalBottomSheet(
  context: context,
  isScrollControlled: true,
  builder:
      (context) => ListenableBuilder(
        listenable: link,
        builder: (context, _) {
          final online = link.state == LinkState.online;
          return _Sheet([
            Text(link.name.isEmpty ? 'Bitaqa Desk' : link.name, style: _title),
            const SizedBox(height: 10),
            if (link.state == LinkState.refused)
              const _Line(
                'triangle-alert',
                C.red,
                'This phone is no longer connected',
                'Someone made a new link on the PC. Scan its new QR code.',
              )
            else if (!online) ...[
              const _Line('monitor', C.quiet, 'Looking for the PC…', 'It connects by itself as soon as the PC answers.'),
              const _Line('check', C.quiet, 'Bitaqa Desk is open on the PC', 'Its icon is next to the clock.'),
              const _Line('wifi', C.quiet, 'The phone is on the same Wi-Fi', 'No Wi-Fi? Plug in the USB cable and run usb-phone.bat.'),
            ] else ...[
              _Line(
                link.cable ? 'usb' : 'wifi',
                C.good,
                link.cable ? 'Connected with the USB cable' : 'Connected over Wi-Fi',
                'Photos travel encrypted, straight to this PC.',
              ),
              link.locked
                  ? const _Line('lock', C.warnEdge, 'Bitaqa Desk is locked', 'Type the password on the PC. Photos wait until then.')
                  : const _Line('check', C.good, 'Bitaqa Desk is open', 'Photos you take appear on its Scan page.'),
              link.extension
                  ? const _Line('puzzle', C.good, 'The browser extension is open', 'Saved customers can be filled into a website.')
                  : const _Line(
                    'puzzle',
                    C.quiet,
                    'The browser extension is closed',
                    'Open it in the browser on the PC to fill a website.',
                  ),
            ],
            const SizedBox(height: 14),
            if (!online && link.state != LinkState.refused) ...[
              FilledButton(onPressed: link.hurry, child: const Text('Search again')),
              const SizedBox(height: 10),
            ],
            OutlinedButton(
              onPressed: () {
                Navigator.pop(context);
                pair();
              },
              child: Text(link.state == LinkState.refused ? 'Scan the QR code' : 'Connect to another PC'),
            ),
          ]);
        },
      ),
);

/// The customers photographed before this one.
Future<void> showPast(BuildContext context, Cards cards, {required void Function(Scan) check}) => showModalBottomSheet(
  context: context,
  isScrollControlled: true,
  builder:
      (context) => ListenableBuilder(
        listenable: cards,
        builder:
            (context, _) => _Sheet([
              const Text('Earlier customers', style: _title),
              const SizedBox(height: 4),
              const Text('Forgotten after 2 hours, or when the app is closed.', style: TextStyle(color: C.quiet, fontSize: 15.5)),
              const SizedBox(height: 8),
              if (cards.past.isEmpty)
                const Padding(padding: EdgeInsets.symmetric(vertical: 18), child: Text('Nobody yet.', style: TextStyle(fontSize: 17))),
              for (final s in cards.past)
                _Past(
                  s,
                  cards.link,
                  redo:
                      s.failed
                          ? () {
                            Navigator.pop(context);
                            cards.redo(s);
                          }
                          : null,
                  check:
                      cards.link.checks && s.fate == 'open' && s.arrived
                          ? () {
                            Navigator.pop(context);
                            check(s);
                          }
                          : null,
                ),
            ]),
      ),
);

/// How this phone takes the photos.
Future<void> showSettings(BuildContext context, Settings settings) => showModalBottomSheet(
  context: context,
  isScrollControlled: true,
  builder:
      (context) => ListenableBuilder(
        listenable: settings,
        builder:
            (context, _) => _Sheet([
              const Text('Settings', style: _title),
              const SizedBox(height: 6),
              _Switch(
                'Card outline on the camera',
                settings.scanner
                    ? 'Not used while the document scanner is on.'
                    : 'Shows where to hold the card. Without it, the whole picture is sent and the PC finds the card.',
                settings.outline,
                settings.scanner ? null : (on) => settings.outline = on,
              ),
              _Switch(
                'Document scanner',
                "Google's scanner opens when you press the button. It finds the edges and cuts the card out, then the contrast is made clearer. "
                    'It needs Google Play services, and the internet the first time.',
                settings.scanner,
                (on) => settings.scanner = on,
              ),
            ]),
      ),
);

class _Switch extends StatelessWidget {
  const _Switch(this.title, this.more, this.on, this.change);
  final String title, more;
  final bool on;
  final ValueChanged<bool>? change;

  @override
  Widget build(BuildContext context) => SwitchListTile(
    contentPadding: const EdgeInsets.symmetric(vertical: 6),
    title: Text(title, style: const TextStyle(fontSize: 17.5, fontWeight: FontWeight.w600)),
    subtitle: Text(more, style: const TextStyle(fontSize: 15.5, height: 1.35, color: C.quiet)),
    value: on,
    onChanged: change,
  );
}

class _Sheet extends StatelessWidget {
  const _Sheet(this.children);
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .8),
    child: SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewPaddingOf(context).bottom),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: children),
    ),
  );
}

class _Line extends StatelessWidget {
  const _Line(this.icon, this.color, this.title, this.more);
  final String icon, title, more;
  final Color color;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 10),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Ico(icon, size: 24, color: color),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
              Text(more, style: const TextStyle(fontSize: 15.5, color: C.quiet)),
            ],
          ),
        ),
      ],
    ),
  );
}

class _Past extends StatelessWidget {
  const _Past(this.scan, this.link, {this.redo, this.check});
  final Scan scan;
  final Link link;
  final VoidCallback? redo, check;

  @override
  Widget build(BuildContext context) {
    final say = about(scan, link), time = TimeOfDay.fromDateTime(scan.at).format(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 9),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(5),
            child: Image.memory(
              scan.shots.values.first.thumb,
              width: 76,
              height: 48,
              fit: BoxFit.cover,
              cacheWidth: 240,
              gaplessPlayback: true,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(say.title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                Text(scan.failed ? say.more : time, style: const TextStyle(fontSize: 15.5, color: C.quiet)),
              ],
            ),
          ),
          const SizedBox(width: 10),
          if (redo ?? check case final go?)
            TextButton(
              onPressed: go,
              child: Text(redo != null ? 'Retake' : 'Check', style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w600)),
            )
          else
            Ico(say.icon, color: say.color),
        ],
      ),
    );
  }
}

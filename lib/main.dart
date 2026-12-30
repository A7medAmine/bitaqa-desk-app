import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'cards.dart';
import 'link.dart';
import 'native.dart';
import 'pair_screen.dart';
import 'scan_screen.dart';
import 'settings.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(['Atkinson Hyperlegible Next', 'Readex Pro'], await rootBundle.loadString('assets/fonts/LICENSE.txt'));
  });
  final kept = await SharedPreferences.getInstance();
  final link = Link(
    route: Native.route,
    store: (pairing) async => pairing == null ? await kept.remove('pc') : await kept.setString('pc', pairing),
  )..load(kept.getString('pc'));
  Native.onNetwork(link.hurry);
  unawaited(Native.clean());
  runApp(Bitaqa(link, Settings(kept)));
}

class Bitaqa extends StatefulWidget {
  const Bitaqa(this.link, this.settings, {super.key});
  final Link link;
  final Settings settings;

  @override
  State<Bitaqa> createState() => _BitaqaState();
}

class _BitaqaState extends State<Bitaqa> with WidgetsBindingObserver {
  late final _cards = Cards(widget.link)..feel = (good) => good ? HapticFeedback.mediumImpact() : HapticFeedback.heavyImpact();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.link.start();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) widget.link.start();
    if (state == AppLifecycleState.paused) widget.link.stop();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Bitaqa',
    debugShowCheckedModeBanner: false,
    theme: theme(),
    // Big letters are fine, up to where the card would no longer fit on the screen.
    builder: (context, child) => MediaQuery.withClampedTextScaling(maxScaleFactor: 1.25, child: child!),
    home: AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarIconBrightness: Brightness.dark,
      ),
      child: ListenableBuilder(
        listenable: widget.link,
        builder:
            (context, _) => AnimatedSwitcher(
              duration: calm(context, 300),
              child:
                  widget.link.pairing == null
                      ? PairScreen(widget.link, key: const ValueKey('pair'))
                      : ScanScreen(link: widget.link, cards: _cards, settings: widget.settings, key: const ValueKey('scan')),
            ),
      ),
    ),
  );
}

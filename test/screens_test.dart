import 'dart:async';

import 'package:bitaqa/cards.dart';
import 'package:bitaqa/check_screen.dart';
import 'package:bitaqa/link.dart';
import 'package:bitaqa/review.dart';
import 'package:bitaqa/settings.dart';
import 'package:bitaqa/sheets.dart';
import 'package:bitaqa/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The PC's side of a check, without a PC.
class FakeLink extends Link {
  FakeLink() : super(store: (_) async {});

  final text = <String, String>{'last_name_fr': 'BENALI', 'last_name_ar': 'بن علي', 'nin': '109980172000420015', 'birth_commune': ''};
  final notes = <String, String>{'last_name_fr': 'Guessed from the Arabic name', 'nin': 'Not sure about this one'};
  final said = <(Map<String, Object?>, List<String>)>[];
  bool saved = false, away = false;

  static const _kinds = {'last_name_fr': 'latin', 'last_name_ar': 'arabic', 'nin': 'digits', 'birth_commune': 'commune'};

  @override
  Future<Review> review(String job) async {
    if (away) throw const Lost();
    return Review({
      'saved_before': false,
      'to_check': notes.length,
      'elsewhere': 0,
      'photos': <String>[],
      'groups': [
        {
          'title': 'From the card',
          'lines': [
            for (final k in text.keys)
              {'key': k, 'label': k, 'kind': _kinds[k], 'text': text[k], 'code': null, 'check': notes[k], 'spot': null},
          ],
        },
      ],
    });
  }

  @override
  Future<Review> correct(String job, {Map<String, Object?> changes = const {}, List<String> right = const []}) async {
    if (away) throw const Lost();
    said.add((changes, right));
    if (changes['nin'] case final String n when n.length != 18) throw Refused('The NIN has 18 digits, this one has ${n.length}');
    if (changes['birth_commune'] == 0) text['birth_commune'] = 'Adrar';
    changes.forEach((k, v) => v is String ? text[k] = v : null);
    [...changes.keys, ...right].forEach(notes.remove);
    return review(job);
  }

  @override
  Future<void> save(String job) async => away ? throw const Lost() : saved = true;

  @override
  Future<Places> places() async => Places({
    'wilayas': [
      [1, 'Adrar', 'أدرار'],
    ],
    'communes': [
      [1, 'Adrar', 'أدرار'],
      [1, 'Réggane', 'رڨان'],
    ],
  });
}

void main() {
  late FakeLink link;
  late Cards cards;
  setUp(() {
    link = FakeLink();
    cards = Cards(link);
  });

  Future<void> open(WidgetTester t, {Size size = const Size(360, 640), double letters = 1.25}) async {
    t.view
      ..physicalSize = size * 3
      ..devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        theme: theme(),
        builder:
            (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(letters)), child: child!),
        home: Builder(
          builder:
              (context) => TextButton(
                onPressed:
                    () => Navigator.push(
                      context,
                      MaterialPageRoute<void>(builder: (_) => CheckScreen(link: link, cards: cards, scan: cards.now)),
                    ),
                child: const Text('open'),
              ),
        ),
      ),
    );
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
  }

  Finder line(String text) => find.widgetWithText(TextField, text);

  testWidgets('lines are found right or corrected, then the customer is saved', (t) async {
    await open(t);
    expect(find.text('2 to check'), findsOneWidget);
    await t.tap(find.text("It's right").first);
    await t.pumpAndSettle();
    expect(link.said.single.$2, ['last_name_fr']);
    expect(find.text('1 to check'), findsOneWidget);

    await t.ensureVisible(line('109980172000420015'));
    await t.enterText(line('109980172000420015'), '12');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(find.text('The NIN has 18 digits, this one has 2'), findsOneWidget);
    await t.tap(find.text('Save anyway')); // not with a line the PC refuses
    await t.pumpAndSettle();
    expect(link.saved, false);

    await t.enterText(line('12'), '109980172000420011');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(find.text('All checked'), findsOneWidget);
    await t.tap(find.text('Save customer'));
    await t.pumpAndSettle();
    expect((link.saved, link.text['nin'], cards.now.fate), (true, '109980172000420011', 'saved'));
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('a commune is looked up by a part of its name, without accents', (t) async {
    await open(t);
    await t.ensureVisible(find.text('Choose'));
    await t.tap(find.text('Choose'));
    await t.pumpAndSettle();
    await t.enterText(find.widgetWithText(TextField, 'Type a part of the name'), 'regg');
    await t.pump();
    expect((find.textContaining('Réggane').evaluate().length, find.textContaining('Adrar').evaluate().length), (1, 0));
    await t.enterText(find.widgetWithText(TextField, 'Type a part of the name'), 'أدرار');
    await t.pump();
    await t.tap(find.textContaining('Adrar'));
    await t.pumpAndSettle();
    expect(link.said.single.$1, {'birth_commune': 0});
  });

  testWidgets('going back sends what was typed, and a lost PC loses nothing', (t) async {
    await open(t);
    link.away = true;
    await t.enterText(line('BENALI'), 'BENALLI');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(find.textContaining('The PC does not answer'), findsOneWidget);
    expect(line('BENALLI'), findsOneWidget);
    link.away = false;
    await t.tap(find.byTooltip('Back'));
    await t.pumpAndSettle();
    expect((link.text['last_name_fr'], find.text('open').evaluate().length), ('BENALLI', 1));
    expect(cards.now.toCheck, 1);
  });

  testWidgets('settings are kept', (t) async {
    SharedPreferences.setMockInitialValues({});
    final kept = await SharedPreferences.getInstance(), settings = Settings(kept);
    expect((settings.outline, settings.scanner), (true, false));
    await t.pumpWidget(
      MaterialApp(
        theme: theme(),
        home: Scaffold(
          body: Builder(builder: (c) => TextButton(onPressed: () => unawaited(showSettings(c, settings)), child: const Text('open'))),
        ),
      ),
    );
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    await t.tap(find.text('Card outline on the camera'));
    await t.pumpAndSettle();
    await t.tap(find.text('Document scanner'));
    await t.pumpAndSettle();
    expect((Settings(kept).outline, Settings(kept).scanner), (false, true));
    expect(find.text('Not used while the document scanner is on.'), findsOneWidget);
  });
}

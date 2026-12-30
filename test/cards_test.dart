import 'package:bitaqa/cards.dart';
import 'package:bitaqa/link.dart';
import 'package:bitaqa/review.dart';
import 'package:bitaqa/words.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'desk.dart';

void main() {
  group('with a real Bitaqa Desk', skip: missing, () {
    late Desk desk;
    late Link link;
    late Cards cards;
    String? kept;

    Link phone() => Link(store: (p) async => kept = p, beat: const Duration(milliseconds: 150));
    void take(Side side) => cards.take(side, Uint8List.fromList(jpeg), jpeg);

    setUp(() async {
      desk = await Desk.open();
      link = phone();
      cards = Cards(link);
    });
    tearDown(() async {
      link.stop();
      await desk.close();
    });
    Future<void> pair() => link.pair(Pairing.scan(desk.about['url'] as String));

    test('front, back, checked and saved', () async {
      await pair();
      expect(cards.step, Side.front);
      take(Side.front);
      expect(cards.step, Side.back); // no waiting for the answer
      take(Side.back);
      expect(cards.step, null);
      await until(() => cards.now.arrived);
      final first = cards.now, said = await desk.tell('look');
      expect(said['drafts'], {
        first.id: ['front', 'back'],
      });
      expect((first.fate, first.toCheck > 0), ('open', true));
      expect(first.shots.values.every((s) => s.photo == null), true); // the phone lets go of it
      await desk.tell('save');
      await until(() => first.fate == 'saved');
      await until(() => cards.now != first); // ready for the next one by itself
      expect((cards.step, cards.past.single), (Side.front, first));
    });

    test('photos wait while the PC is locked, then go by themselves', () async {
      await pair();
      await desk.tell('lock');
      await until(() => link.locked);
      take(Side.front);
      take(Side.back);
      await Future<void>.delayed(const Duration(milliseconds: 400));
      expect(cards.unsent, 2);
      expect((await desk.tell('look'))['taken'], isEmpty);
      await desk.tell('unlock');
      await until(() => cards.now.arrived);
      expect((await desk.tell('look'))['taken'], ['front', 'back']);
    });

    test('photos wait while the phone is away from the PC', () async {
      await pair();
      link.stop();
      final away = phone(), waiting = Cards(away);
      away.load(kept);
      waiting.take(Side.front, Uint8List.fromList(jpeg), jpeg);
      expect(waiting.unsent, 1);
      away.start();
      await until(() => waiting.now.shots[Side.front]!.way == Way.read);
      away.stop();
    });

    test('an unreadable front is asked for again after the back', () async {
      await pair();
      await desk.tell('unreadable');
      take(Side.front);
      await until(() => cards.now.failed);
      expect(cards.step, Side.back); // don't change the question while someone is aiming
      take(Side.back);
      expect(cards.step, Side.front);
      expect(cards.now.shots[Side.front]!.problem, contains("Can't find the card"));
      await desk.tell('readable');
      take(Side.front);
      await until(() => cards.now.arrived);
      final all = (await desk.tell('look'))['drafts'] as Map;
      expect(all.length, 1);
      expect(all[cards.now.id], unorderedEquals(['front', 'back']));
    });

    test('a driving licence needs no back', () async {
      await pair();
      await desk.tell('licence');
      take(Side.front);
      await until(() => cards.now.arrived);
      expect((cards.now.licence, cards.step), (true, null));
    });

    test('the PC was locked in between and forgot the front', () async {
      await pair();
      take(Side.front);
      await until(() => cards.now.arrived);
      await desk.tell('lock');
      await until(() => cards.now.failed);
      expect(cards.now.shots[Side.front]!.problem, contains('Take it again'));
      await desk.tell('unlock');
      take(Side.front);
      take(Side.back);
      await until(() => cards.now.arrived);
    });

    test('checked, corrected and saved on the phone', () async {
      await pair();
      expect(link.checks, true);
      take(Side.front);
      take(Side.back);
      await until(() => cards.now.arrived);
      final scan = cards.now;
      var r = await link.review(scan.id);
      expect((r['nin']!.text, r['last_name_fr']!.text, r.toCheck), ('109980172000420015', 'BENALI', scan.toCheck));
      expect((r['sex']!.check, r['sex']!.spot!.photo), ('Not sure about this one', 'front'));
      expect(await link.picture(scan.id, 'front'), isNotEmpty);

      await expectLater(link.correct(scan.id, changes: {'nin': '12'}), throwsA(isA<Refused>()));
      r = await link.correct(scan.id, changes: {'sex': 'M', 'birth_date': '4/3/1998', 'last_name_fr': 'BENALLI'});
      expect((r['sex']!.check, r['sex']!.text, r['birth_date']!.text), (null, 'M / ذكر', '04/03/1998'));
      final places = await link.places(), algiers = Places.find(places.wilayas, 'alger').first;
      expect(places.of(algiers.code).every((c) => c.wilaya == 16), true);
      r = await link.correct(
        scan.id,
        changes: {'birth_wilaya': algiers.code},
        right: [
          for (final l in r.lines)
            if (l.check != null) l.key,
        ],
      );
      cards.checked(scan, r.toCheck);
      expect((scan.toCheck, r['birth_wilaya']!.code), (0, 16));

      await link.save(scan.id);
      cards.saved(scan);
      expect((await desk.tell('look'))['saved'], [
        {'nin': '109980172000420015', 'last_name_fr': 'BENALLI', 'first_name_fr': 'YACINE', 'birth_date': '1998-03-04', 'birth_wilaya': 16},
      ]);
      await until(() => cards.now != scan); // ready for the next one by itself
      expect(cards.past.single.fate, 'saved');
      await expectLater(link.review(scan.id), throwsA(isA<Refused>())); // the phone can't look at it any more
      expect(link.state, LinkState.online);
    });

    test('an older Bitaqa Desk is still used for photos only', () async {
      await desk.tell('old');
      await pair();
      take(Side.front);
      await until(() => cards.now.arrived);
      expect(link.checks, false);
      expect(about(cards.now, link).more, 'Compare them with the card on the PC, then save.');
    });

    test('a failed photo of the customer before can be taken again', () async {
      await pair();
      await desk.tell('unreadable');
      take(Side.front);
      await until(() => cards.now.failed);
      cards.next();
      final bad = cards.past.single;
      cards.redo(bad);
      expect((cards.now, cards.past.length, cards.step), (bad, 0, Side.back));
    });
  });
}

import 'dart:io';

import 'package:bitaqa/link.dart';
import 'package:flutter_test/flutter_test.dart';

import 'desk.dart';

void main() {
  group('the QR code', () {
    const print = 'abcdefghijklmnopqrst_-';

    test('Wi-Fi and USB codes lead to the same encrypted door', () {
      final wifi = Pairing.scan('https://192.168.1.20:8778/p/tok-en_1#$print');
      expect((wifi.host, wifi.port, wifi.token, wifi.print), ('192.168.1.20', 8778, 'tok-en_1', print));
      final usb = Pairing.scan('http://localhost:8779/p/tok-en_1#$print');
      expect((usb.host, usb.port), ('127.0.0.1', 8778));
    });

    test('is kept whole', () {
      final p = Pairing.scan('https://192.168.1.20:8778/p/t#$print').at('10.0.0.5', "AHMED'S PC 🔥");
      final q = Pairing.load(p.save());
      expect((q.host, q.port, q.token, q.print, q.name), (p.host, p.port, p.token, p.print, p.name));
    });

    test('of something else, or of an old Bitaqa Desk, is explained', () {
      for (final junk in [
        '',
        'hello',
        'https://example.com/',
        'https://example.com/p/x#$print',
        'WIFI:S:home;;',
        'https://192.168.1.2:8778/q/t#$print',
      ]) {
        expect(
          () => Pairing.scan(junk),
          throwsA(isA<Refused>().having((e) => e.message, 'message', contains('not the code'))),
          reason: junk,
        );
      }
      expect(
        () => Pairing.scan('https://192.168.1.2:8778/p/t'),
        throwsA(isA<Refused>().having((e) => e.message, 'message', contains('too old'))),
      );
    });
  });

  group('with a real Bitaqa Desk', skip: missing, () {
    late Desk desk;
    late Link link;
    String? kept;

    Link phone() => Link(store: (p) async => kept = p, beat: const Duration(milliseconds: 150), thorough: false);

    setUp(() async {
      desk = await Desk.open();
      kept = null;
      link = phone();
    });
    tearDown(() async {
      link.stop();
      await desk.close();
    });
    Future<void> pair() => link.pair(Pairing.scan(desk.about['url'] as String));

    test('paired once, it connects by itself next time', () async {
      await pair();
      expect((link.ready, link.name), (true, desk.about['name']));
      link.stop();
      final next = phone()..load(kept);
      expect(next.state, LinkState.searching);
      next.start();
      await until(() => next.ready);
      next.stop();
    });

    test('the USB code pairs too', () async {
      await link.pair(Pairing.scan(desk.about['usb'] as String));
      expect(link.cable && link.ready, true);
    });

    test('the PC is found again when its address changed', () async {
      final pc = Pc(Pairing.scan(desk.about['url'] as String));
      final time = Stopwatch()..start();
      expect(desk.about['ips'], contains(await pc.find(['192.0.2.1'], everywhere: false)));
      expect(time.elapsedMilliseconds, lessThan(2500));
      pc.close();
    });

    test('another PC at the same address learns nothing', () async {
      final right = Pairing.scan(desk.about['url'] as String);
      final pc = Pc(Pairing(token: right.token, print: 'A' * 22, port: right.port, host: right.host));
      await expectLater(pc.hello(right.host, const []), throwsA(isA<Lost>()));
      await expectLater(link.pair(pc.pairing), throwsA(isA<Lost>()));
      expect(kept, null);
      pc.close();
    });

    test('a new link in Setup ends this one', () async {
      await pair();
      await desk.tell('reset');
      await until(() => link.state == LinkState.refused);
    });

    test('the extension is seen', () async {
      await pair();
      expect(link.extension, false);
      await desk.tell('extension');
      await until(() => link.extension);
    });
  });

  test('photos are in memory only', () {
    final code = Directory('lib').listSync().whereType<File>().map((f) => f.readAsStringSync()).join();
    expect(code, isNot(contains('writeAs')));
  });
}

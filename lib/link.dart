/// The link to Bitaqa Desk on the PC: paired once with the QR code, then found again by itself.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import 'review.dart';

/// The PC can't be reached now. It may come back by itself.
class Lost implements Exception {
  const Lost();
}

/// The PC is there, but Bitaqa Desk waits for its password.
class Locked implements Exception {
  const Locked();
}

/// The right PC, but it no longer accepts this phone: someone made a new link in its Setup.
class Unknown implements Exception {
  const Unknown();
}

/// The PC, or the QR code, says what a person must do.
class Refused implements Exception {
  const Refused(this.message);
  final String message;
}

/// What the QR code on the PC says: `https://192.168.1.20:8778/p/<token>#<print>`.
///
/// [print] is the start of the SHA-256 of the PC's certificate, so the phone knows its own PC wherever it is on the
/// network, and nobody else can pretend to be it.
@immutable
class Pairing {
  const Pairing({required this.token, required this.print, required this.port, required this.host, this.name = ''});

  factory Pairing.scan(String text) {
    final u = Uri.tryParse(text.trim());
    final path = u?.pathSegments ?? const [];
    if (u == null || path.length != 2 || path[0] != 'p' || path[1].isEmpty || !u.hasPort) {
      throw const Refused('This is not the code of Bitaqa Desk. On the PC, open Scan.');
    }
    if (!RegExp(r'^[\w-]{22}$').hasMatch(u.fragment)) {
      throw const Refused('Bitaqa Desk on this PC is too old for the app. Update it, then scan again.');
    }
    // The USB code is for the camera page, one door further. The app always uses the encrypted door.
    final port = u.scheme == 'https' ? u.port : u.port - 1;
    return Pairing(token: path[1], print: u.fragment, port: port, host: u.host == 'localhost' ? usb : u.host);
  }

  factory Pairing.load(String text) {
    final j = jsonDecode(text) as Map<String, dynamic>;
    return Pairing(token: j['token'], print: j['print'], port: j['port'], host: j['host'], name: j['name']);
  }

  /// With usb-phone.bat, the PC answers on the phone's own address.
  static const usb = '127.0.0.1';

  final String token, print, host, name;
  final int port;

  String save() => jsonEncode({'token': token, 'print': print, 'port': port, 'host': host, 'name': name});
  Pairing at(String host, String name) => Pairing(token: token, print: print, port: port, host: host, name: name);
}

/// What the PC tells about itself and about the scans asked for.
class Hello {
  Hello(Map<String, dynamic> j)
    : name = j['name'] as String,
      locked = j['locked'] as bool,
      extension = j['extension'] as bool,
      check = j['check'] == true,
      jobs = (j['jobs'] as Map).map((k, v) => MapEntry(k as String, (v['state'] as String, v['to_check'] as int?)));

  final String name;
  final bool locked, extension;

  /// This Bitaqa Desk lets the phone check what it read. Older ones only take photos.
  final bool check;

  /// scan: (open, saved, deleted or gone; how many lines a person must check)
  final Map<String, (String, int?)> jobs;
}

/// One paired PC. Every connection is encrypted, and checked before anything is said.
class Pc {
  Pc(this.pairing) {
    _http
      ..findProxy = ((_) => 'DIRECT')
      ..connectionTimeout = const Duration(seconds: 4)
      ..idleTimeout = const Duration(seconds: 25) // the PC hangs up after 30
      ..connectionFactory = _connect;
  }

  /// The PC may move to another address or get another name; its token and certificate stay.
  Pairing pairing;
  final _http = HttpClient();
  static final _nobody = SecurityContext(withTrustedRoots: false);

  Future<ConnectionTask<Socket>> _connect(Uri url, String? _, int? _) async {
    // The certificate is home-made, so no authority vouches for it. It must be exactly the one in the QR code.
    final task = await SecureSocket.startConnect(url.host, url.port, context: _nobody, onBadCertificate: (_) => true);
    return ConnectionTask.fromSocket(
      task.socket.then((s) {
        final seen = s.peerCertificate;
        if (seen != null && fingerprint(seen.der) == pairing.print) return s;
        s.destroy();
        throw const HandshakeException('Another certificate');
      }),
      task.cancel,
    );
  }

  static String fingerprint(Uint8List der) => base64Url.encode(sha256.convert(der).bytes.sublist(0, 16)).replaceAll('=', '');

  Future<Hello> hello(String host, Iterable<String> jobs, {Duration limit = const Duration(seconds: 5)}) async =>
      Hello(await _ask('GET', host, 'hello', {'jobs': jobs.join(',')}, null, limit));

  /// Sends one photo and waits until the PC has read it. Gives the PC's name for the scan, its sides, and how many
  /// lines a person must check.
  Future<(String, List<String>, int)> photo(String host, String side, String job, Uint8List jpeg) async {
    final j = await _ask('POST', host, 'photo', {'side': side, 'job': job}, jpeg, const Duration(seconds: 75));
    return (j['job'] as String, (j['sides'] as List).cast<String>(), j['to_check'] as int);
  }

  static const _soon = Duration(seconds: 8);
  static Uint8List _json(Object what) => utf8.encode(jsonEncode(what));

  /// What was read on an open scan of this phone.
  Future<Review> review(String host, String job) async => Review(await _ask('GET', host, 'scan/$job', const {}, null, _soon));

  /// [changes]: what a person typed or chose. [right]: lines compared with the card and found right.
  Future<Review> correct(String host, String job, Map<String, Object?> changes, List<String> right) async =>
      Review(await _ask('POST', host, 'scan/$job', const {}, _json({'changes': changes, 'right': right}), _soon));

  Future<void> save(String host, String job) => _ask('POST', host, 'scan/$job/save', const {}, null, _soon);

  /// The photo the PC made flat and straight.
  Future<Uint8List> picture(String host, String job, String side) => _fetch('GET', host, 'scan/$job/photo/$side', const {}, null, _soon);

  Future<Places> places(String host) async => Places(await _ask('GET', host, 'places', const {}, null, _soon));

  Future<Map<String, dynamic>> _ask(
    String method,
    String host,
    String what,
    Map<String, String> query,
    Uint8List? body,
    Duration limit, //
  ) async {
    final bytes = await _fetch(method, host, what, query, body, limit);
    try {
      return jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    } on FormatException catch (_) {
      throw const Lost();
    }
  }

  Future<Uint8List> _fetch(
    String method,
    String host,
    String what,
    Map<String, String> query,
    Uint8List? body,
    Duration limit, //
  ) async {
    HttpClientRequest? request;
    Future<(int, Uint8List)> talk() async {
      final r =
          request = await _http.openUrl(
            method,
            Uri(
              scheme: 'https',
              host: host,
              port: pairing.port,
              path: '/p/${pairing.token}/$what',
              queryParameters: query.isEmpty ? null : query,
            ),
          );
      if (body != null) {
        r.contentLength = body.length;
        r.add(body);
      }
      final answer = await r.close();
      final bytes = BytesBuilder(copy: false);
      await answer.forEach(bytes.add);
      return (answer.statusCode, bytes.takeBytes());
    }

    final int status;
    final Uint8List said;
    String? why;
    try {
      (status, said) = await talk().timeout(limit);
      if (status != 200) why = (jsonDecode(utf8.decode(said)) as Map<String, dynamic>)['error'] as String?;
    } on Exception catch (_) {
      request?.abort();
      throw const Lost();
    }
    return switch (status) {
      200 => said,
      403 => throw const Locked(),
      404 => throw const Unknown(),
      _ => throw Refused(why ?? 'Something went wrong. Please try again.'),
    };
  }

  /// Looks for the PC: at the addresses it had, by calling out to the whole network, then door by door.
  Future<String?> find(Iterable<String> known, {bool everywhere = true}) async {
    final found = Completer<String?>(), tried = <String>{}, under = <Future<void>>[];
    void knock(String host) {
      if (found.isCompleted || !tried.add(host)) return;
      under.add(
        hello(host, const []).then(
          (_) => found.isCompleted ? null : found.complete(host),
          onError: (Object e) {
            if (e is Unknown && !found.isCompleted) found.completeError(e);
          },
        ),
      );
    }

    known.forEach(knock);
    RawDatagramSocket? ear;
    Future<void> search() async {
      final mine = await _addresses(), nets = {for (final a in mine) a.substring(0, a.lastIndexOf('.') + 1)};
      try {
        final s = ear = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
        s.broadcastEnabled = true;
        s.listen((e) {
          final d = e == RawSocketEvent.read ? s.receive() : null;
          if (d != null && latin1.decode(d.data) == 'bitaqa!${pairing.print}') knock(d.address.address);
        }, onError: (_) {});
        for (final wait in const [150, 300, 600]) {
          for (final to in ['255.255.255.255', for (final n in nets) '${n}255']) {
            try {
              s.send(latin1.encode('bitaqa?${pairing.print}'), InternetAddress(to), pairing.port);
            } on SocketException catch (_) {} // this network does not allow it
          }
          await Future<void>.delayed(Duration(milliseconds: wait));
          if (found.isCompleted) return;
        }
      } on SocketException catch (_) {}
      if (!everywhere) return;
      // Many routers drop such calls between Wi-Fi devices, so try every address of the network, 48 at a time.
      final doors =
          [
            for (final n in nets)
              for (var i = 1; i < 255; i++) '$n$i',
          ].where((a) => !mine.contains(a)).iterator;
      await Future.wait([
        for (var i = 0; i < 48; i++)
          () async {
            while (!found.isCompleted && doors.moveNext()) {
              final host = doors.current;
              try {
                (await Socket.connect(host, pairing.port, timeout: const Duration(milliseconds: 700))).destroy();
                knock(host);
              } on SocketException catch (_) {}
            }
          }(),
      ]);
    }

    unawaited(() async {
      await search();
      await Future.wait(under);
      if (!found.isCompleted) found.complete(null);
    }());
    try {
      return await found.future;
    } finally {
      ear?.close();
    }
  }

  /// This phone's own addresses on Wi-Fi, a cable, or its hotspot. Never the mobile network: no PC is there.
  static Future<List<String>> _addresses() async {
    final near = RegExp(r'^(wlan|swlan|ap|softap|wifi|eth|usb|rndis|ncm|bt-pan|bnep|br)');
    return [
      for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4))
        if (!Platform.isAndroid || near.hasMatch(i.name))
          for (final a in i.addresses) a.address,
    ];
  }

  void close() => _http.close(force: true);
}

enum LinkState { none, searching, online, refused }

/// Keeps the connection alive while the app is open, and brings it back when it breaks.
class Link extends ChangeNotifier {
  Link({required this.store, this.route, this.beat = const Duration(milliseconds: 2500), this.thorough = true});

  /// Keeps the pairing on this phone.
  final Future<void> Function(String? pairing) store;

  /// Chooses between the Wi-Fi and the network Android prefers.
  final Future<void> Function(bool wifi)? route;
  final Duration beat;

  /// Try every address of the network when the PC doesn't answer the call.
  final bool thorough;

  /// The scans whose fate is still open.
  Iterable<String> Function() following = () => const [];

  Pc? _pc;
  String? _host;
  int _round = 0;
  Completer<void>? _nap;
  LinkState state = LinkState.none;
  Hello? last;
  DateTime asked = DateTime(0);

  Pairing? get pairing => _pc?.pairing;
  String get name => pairing?.name ?? '';
  bool get ready => state == LinkState.online && _host != null && !(last?.locked ?? true);
  bool get locked => state == LinkState.online && (last?.locked ?? false);
  bool get extension => state == LinkState.online && (last?.extension ?? false);
  bool get cable => _host == Pairing.usb;

  /// Can what the PC read be checked on this phone?
  bool get checks => last?.check ?? false;

  void load(String? saved) {
    if (saved != null) _pc = Pc(Pairing.load(saved));
    if (_pc != null) state = LinkState.searching;
  }

  /// First contact, right after the QR code was scanned. Nothing is kept unless the PC answers.
  Future<void> pair(Pairing p) async {
    final pc = Pc(p);
    try {
      String? host;
      for (final wifi in const [true, false]) {
        await route?.call(wifi);
        if ((host = await pc.find({p.host, Pairing.usb}, everywhere: thorough)) != null) break;
      }
      if (host == null) throw const Lost();
      final hello = await pc.hello(host, const []);
      stop();
      _pc?.close();
      _pc = Pc(p.at(host, hello.name));
      await store(pairing!.save());
      _host = host;
      _heard(hello);
      start();
    } finally {
      pc.close();
    }
  }

  Future<void> forget() async {
    stop();
    _pc?.close();
    _pc = null;
    _host = last = null;
    await store(null);
    _be(LinkState.none);
  }

  void start() {
    if (_pc != null) unawaited(_run(++_round));
  }

  void stop() {
    _round++;
    _wake();
  }

  /// Something changed (the Wi-Fi, a tap on "Search again"): don't wait for the next turn.
  void hurry() => state == LinkState.refused ? start() : _wake();

  void _wake() {
    if (_nap case final n? when !n.isCompleted) n.complete();
  }

  Future<void> _sleep(Duration d) async {
    final nap = _nap = Completer<void>(), t = Timer(d, () => nap.isCompleted ? null : nap.complete());
    await nap.future;
    t.cancel();
  }

  Future<void> _run(int round) async {
    var misses = 1, searches = 0; // after a pause, one missed answer is enough to go looking
    final pc = _pc!;
    while (round == _round) {
      try {
        final host = _host;
        if (host != null) {
          final at = DateTime.now();
          final hello = await pc.hello(host, following(), limit: Duration(seconds: misses > 0 ? 2 : 3));
          if (round != _round) return;
          asked = at;
          misses = searches = 0;
          _heard(hello);
          await _sleep(beat);
          continue;
        }
        // Usually it answers at once; then nobody needs to see that it was gone.
        final gone = Timer(Duration(milliseconds: searches == 0 ? 700 : 0), () => round == _round ? _be(LinkState.searching) : null);
        final String? found;
        try {
          await route?.call(searches.isEven);
          found = await pc.find({pairing!.host, Pairing.usb}, everywhere: thorough && searches % 4 < 2);
        } finally {
          gone.cancel();
        }
        if (round != _round) return;
        if ((_host = found) == null) await _sleep(Duration(seconds: min(1 + searches++, 8)));
      } on Lost {
        if (round != _round) return;
        if (++misses > 1) _host = null;
      } on Unknown {
        if (round != _round) return;
        _host = null;
        return _be(LinkState.refused);
      } on Exception catch (_) {
        await _sleep(beat); // an answer we don't understand
      }
    }
  }

  void _heard(Hello hello) {
    final host = _host!, p = pairing!;
    if (p.host != host && host != Pairing.usb || p.name != hello.name) {
      final here = p.at(host == Pairing.usb ? p.host : host, hello.name);
      _pc!.pairing = here;
      unawaited(store(here.save()));
    }
    last = hello;
    _be(LinkState.online);
  }

  void _be(LinkState s) {
    state = s;
    notifyListeners();
  }

  Future<T> _with<T>(Future<T> Function(Pc pc, String host) what) async {
    final host = _host, pc = _pc;
    if (host == null || pc == null) throw const Lost();
    return what(pc, host);
  }

  Future<(String, List<String>, int)> send(String side, String job, Uint8List jpeg) => _with((pc, host) => pc.photo(host, side, job, jpeg));
  Future<Review> review(String job) => _with((pc, host) => pc.review(host, job));
  Future<Review> correct(String job, {Map<String, Object?> changes = const {}, List<String> right = const []}) =>
      _with((pc, host) => pc.correct(host, job, changes, right));
  Future<void> save(String job) => _with((pc, host) => pc.save(host, job));
  Future<Uint8List> picture(String job, String side) => _with((pc, host) => pc.picture(host, job, side));

  Places? _places;
  Future<Places> places() async => _places ??= await _with<Places>((pc, host) => pc.places(host));
}

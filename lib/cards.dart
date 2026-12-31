/// The photos: which one to take next, and their way to the PC. Everything here is in memory only.
library;

import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'link.dart';

enum Side { front, back, receipt }

enum Way { waiting, sending, read, failed }

class Shot {
  Shot(this.photo, this.thumb);

  /// Dropped as soon as the PC has it.
  Uint8List? photo;
  final Uint8List thumb;
  Way way = Way.waiting;
  String problem = '';
  int tries = 0;
}

/// One customer's card or receipt.
class Scan {
  Scan() : id = _newId();

  static final _dice = Random.secure();
  static String _newId() => [for (var i = 0; i < 8; i++) _dice.nextInt(256).toRadixString(16).padLeft(2, '0')].join();

  /// Chosen here, so a photo sent twice after a lost answer stays one scan on the PC.
  String id;
  final at = DateTime.now();
  final shots = <Side, Shot>{};

  /// '' until read, then what the PC says: open, saved, deleted or gone.
  String fate = '';
  int toCheck = 0;
  DateTime touched = DateTime.now();

  /// A driving licence, put in the place of an ID card.
  bool licence = false;

  /// The PC needs no other photo. The front of a driving licence is enough by itself, its back is welcome.
  bool whole = false;

  bool get ended => fate == 'saved' || fate == 'deleted' || fate == 'gone';
  bool get failed => shots.values.any((s) => s.way == Way.failed);
  bool get arrived => shots.isNotEmpty && shots.values.every((s) => s.way == Way.read);
}

class Cards extends ChangeNotifier {
  Cards(this.link) {
    link.addListener(_heard);
    link.following = () => [..._all.where((s) => s.fate == 'open').map((s) => s.id)];
  }

  final Link link;
  final past = <Scan>[];
  Scan now = Scan();
  bool paper = false; // a deposit receipt instead of a card
  /// For a short buzz: true when a customer is complete, false when a photo must be taken again.
  void Function(bool good)? feel;
  Side? _again;
  bool _busy = false;
  Timer? _turn;

  bool get repeating => _again != null;
  Iterable<Scan> get _all => [now, ...past];
  int get unsent => _all.expand((s) => s.shots.values).where((s) => s.way == Way.waiting || s.way == Way.sending).length;

  /// The photo to take now, or null when there is nothing left to photograph.
  Side? get step {
    if (_again != null) return _again;
    final sides = [if (paper) Side.receipt else Side.front, if (!paper && (!now.whole || now.shots[Side.back] != null)) Side.back];
    for (final s in sides) {
      if (now.shots[s] == null) return s;
    }
    for (final s in sides) {
      if (now.shots[s]!.way == Way.failed) return s;
    }
    return null;
  }

  void take(Side side, Uint8List photo, Uint8List thumb) {
    now.shots[side] = Shot(photo, thumb);
    now.touched = DateTime.now();
    _again = null;
    notifyListeners();
    unawaited(_send());
  }

  /// Tap on a side: take it now, or again. Tap once more: leave it.
  void again(Side side) {
    _turn?.cancel(); // not on to the next customer while someone takes a photo of this one
    _turn = null;
    _again = _again == side ? null : side;
    notifyListeners();
  }

  void next() {
    _turn?.cancel();
    _turn = _again = null;
    if (now.shots.isNotEmpty) past.insert(0, now);
    if (past.length > 30) past.removeLast();
    now = Scan();
    notifyListeners();
  }

  /// A photo of an earlier customer was not readable: back to that one.
  void redo(Scan scan) {
    _turn?.cancel();
    _turn = _again = null;
    past.remove(scan);
    if (now.shots.isNotEmpty) past.insert(0, now);
    now = scan;
    paper = scan.shots.containsKey(Side.receipt);
    notifyListeners();
  }

  /// A person looked at this scan on the phone, and the PC answered how many lines are left.
  void checked(Scan scan, int toCheck) {
    scan
      ..toCheck = toCheck
      ..touched = DateTime.now();
    notifyListeners();
  }

  /// Saved from the phone.
  void saved(Scan scan) {
    scan
      ..fate = 'saved'
      ..touched = DateTime.now();
    _ready();
    notifyListeners();
  }

  /// This customer is finished: the phone gets ready for the next one by itself.
  void _ready() {
    if (step == null && now.ended) _turn ??= Timer(const Duration(milliseconds: 1800), next);
  }

  void choose({required bool paper}) {
    if (this.paper == paper) return;
    this.paper = paper;
    next();
  }

  /// Photos are not kept longer than on the PC.
  void tidy() {
    final old = DateTime.now().subtract(const Duration(hours: 2));
    past.removeWhere((s) => s.at.isBefore(old));
    if (now.shots.isNotEmpty && now.touched.isBefore(old)) now = Scan();
  }

  Future<void> _send() async {
    if (_busy) return;
    _busy = true;
    try {
      while (link.ready) {
        // Oldest customer first, and the front before the back.
        final (scan, side) =
            [
              for (final s in _all.toList().reversed)
                for (final side in Side.values)
                  if (s.shots[side]?.way == Way.waiting) (s, side),
            ].firstOrNull ??
            (null, null);
        if (scan == null) return;
        final shot = scan.shots[side]!;
        shot.way = Way.sending;
        notifyListeners();
        try {
          final (id, sides, toCheck) = await link.send(side!.name, scan.id, shot.photo!);
          shot
            ..way = Way.read
            ..photo = null;
          if (scan.shots[side] != shot) continue; // taken again meanwhile
          scan
            ..id = id
            ..toCheck = toCheck
            ..fate = 'open'
            ..touched = DateTime.now();
          if (side == Side.front) {
            // An ID card and a licence of one person share one scan on the PC.
            scan.licence = sides.contains('licence') && !sides.contains('front');
            scan.whole = scan.licence || sides.contains('back');
          }
          if (sides.first == 'receipt' && side != Side.receipt) {
            // The PC saw that this was a receipt, put in the wrong place.
            scan.shots
              ..clear()
              ..[Side.receipt] = shot;
            if (scan == now) paper = true;
          }
          if (scan == now && step == null && scan.arrived) feel?.call(true);
        } on Refused catch (e) {
          _fail(shot, e.message);
        } on Exception catch (e) {
          shot.way = Way.waiting; // it stays here and goes when the PC is back
          if (e is Lost && ++shot.tries > 4) _fail(shot, 'The PC did not answer. Take it again.');
          link.hurry();
          return;
        } finally {
          notifyListeners();
        }
      }
    } finally {
      _busy = false;
    }
  }

  void _fail(Shot shot, String why) {
    shot
      ..way = Way.failed
      ..photo = null
      ..problem = why;
    feel?.call(false);
  }

  /// News from the PC about the scans, and maybe the connection is back.
  void _heard() {
    tidy();
    for (final s in _all) {
      final news = link.last?.jobs[s.id];
      if (news == null || s.fate != 'open' || !link.asked.isAfter(s.touched)) continue;
      final (state, toCheck) = news;
      s
        ..fate = state
        ..toCheck = toCheck ?? s.toCheck;
      if (state == 'gone' && s == now) {
        s.fate = '';
        for (final shot in s.shots.values.where((x) => x.way == Way.read)) {
          _fail(shot, 'The PC was locked and forgot this photo. Take it again.');
        }
      }
    }
    _ready();
    notifyListeners();
    unawaited(_send());
  }
}

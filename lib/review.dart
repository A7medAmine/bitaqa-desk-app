/// What the PC read on a card, line by line, to compare with the card and correct.
library;

import 'dart:ui';

import 'package:flutter/foundation.dart';

/// Where a line is printed: a piece of one of the photos, as fractions. [shape] is the photo's width / height, or 0
/// when the photo is nothing but this line.
typedef Spot = ({String photo, Rect box, double shape});

@immutable
class Line {
  Line(Map<String, dynamic> j)
    : key = j['key'] as String,
      label = j['label'] as String,
      kind = j['kind'] as String,
      text = j['text'] as String,
      code = j['code'] as int?,
      check = j['check'] as String?,
      spot = _spot(j['spot'] as Map<String, dynamic>?);

  final String key, label, text;

  /// latin, arabic, digits, code, date, sex, yes, wilaya or commune.
  final String kind;

  /// Which wilaya or commune, in the lists of the PC.
  final int? code;

  /// Why a person must look at it, or null.
  final String? check;
  final Spot? spot;

  static Spot? _spot(Map<String, dynamic>? j) {
    if (j == null) return null;
    final [x, y, w, h] = [for (final v in j['box'] as List) (v as num).toDouble()];
    return (photo: j['photo'] as String, box: Rect.fromLTWH(x, y, w, h), shape: (j['shape'] as num).toDouble());
  }
}

@immutable
class Review {
  Review(Map<String, dynamic> j)
    : savedBefore = j['saved_before'] as bool,
      toCheck = j['to_check'] as int,
      elsewhere = j['elsewhere'] as int,
      photos = (j['photos'] as List).cast<String>(),
      groups = [
        for (final g in j['groups'] as List)
          (title: g['title'] as String, lines: [for (final l in g['lines'] as List) Line(l as Map<String, dynamic>)]),
      ];

  /// A returning customer: saving adds to what the PC already has.
  final bool savedBefore;

  /// All the lines to look at, and how many of them are only on the PC.
  final int toCheck, elsewhere;
  final List<String> photos;
  final List<({String title, List<Line> lines})> groups;

  Iterable<Line> get lines => groups.expand((g) => g.lines);
  Line? operator [](String key) => lines.where((l) => l.key == key).firstOrNull;
}

typedef Place = ({int code, int wilaya, String fr, String ar});

/// The wilayas and communes of the PC's lists.
@immutable
class Places {
  Places(Map<String, dynamic> j)
    : wilayas = [for (final w in j['wilayas'] as List) (code: w[0] as int, wilaya: w[0] as int, fr: w[1] as String, ar: w[2] as String)],
      communes = [
        for (final (i, c) in (j['communes'] as List).indexed) (code: i, wilaya: c[0] as int, fr: c[1] as String, ar: c[2] as String),
      ]..sort((a, b) => fold(a.fr).compareTo(fold(b.fr)));

  final List<Place> wilayas, communes;

  /// The communes of a wilaya. Wilayas 59-69 are newer than the list, so theirs are still under the old one: all.
  List<Place> of(int? wilaya) => wilaya == null || wilaya > 58 ? communes : [...communes.where((c) => c.wilaya == wilaya)];

  static List<Place> find(List<Place> places, String text) {
    final words = fold(text).split(' ').where((w) => w.isNotEmpty);
    return [
      ...places.where((p) {
        final all = '${p.wilaya} ${fold(p.fr)} ${fold(p.ar)}';
        return words.every(all.contains);
      }),
    ];
  }

  static const _same = {
    'é': 'e', 'è': 'e', 'ê': 'e', 'ë': 'e', 'à': 'a', 'â': 'a', 'î': 'i', 'ï': 'i', 'ô': 'o', 'û': 'u', 'ù': 'u', 'ç': 'c', //
    'أ': 'ا', 'إ': 'ا', 'آ': 'ا', 'ى': 'ي', 'ة': 'ه', "'": ' ', '-': ' ',
  };

  /// One spelling for looking up: no accents, one form of alef, ya and ta marbuta.
  static String fold(String s) => s.toLowerCase().split('').map((c) => _same[c] ?? c).join();
}

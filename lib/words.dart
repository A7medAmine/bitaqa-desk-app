import 'package:flutter/material.dart';

import 'cards.dart';
import 'link.dart';
import 'theme.dart';

typedef Say = ({String icon, Color color, String title, String more});

/// What to say about a customer whose photos are taken.
Say about(Scan s, Link link) {
  Say say(String icon, Color color, String title, [String more = '']) => (icon: icon, color: color, title: title, more: more);
  const wait = 'The photos wait here and go by themselves.';
  final what = s.shots.containsKey(Side.receipt) ? 'receipt' : 'card';
  if (s.failed) {
    final bad = s.shots.entries.firstWhere((e) => e.value.way == Way.failed);
    return say('triangle-alert', C.warnEdge, 'Take the ${bad.key.name} again', bad.value.problem);
  }
  if (!s.arrived) {
    if (link.locked) return say('lock', C.warnEdge, 'Unlock Bitaqa Desk', wait);
    if (!link.ready) return say('clock', C.quiet, 'Waiting for the PC', wait);
    return say('refresh-cw', C.blue, 'Reading…', 'The PC reads the $what.');
  }
  return switch (s.fate) {
    'saved' => say('check', C.good, 'Saved on the PC', 'Ready for the next customer.'),
    'deleted' => say('trash-2', C.quiet, 'Deleted on the PC'),
    'gone' => say('triangle-alert', C.warnEdge, 'Not saved', 'The PC was locked before this customer was saved.'),
    _ when s.toCheck > 0 => say(
      'monitor',
      C.warnEdge,
      '${s.toCheck} ${s.toCheck == 1 ? 'line' : 'lines'} to check',
      link.checks ? 'Compare them with the $what here or on the PC, then save.' : 'Compare them with the $what on the PC, then save.',
    ),
    _ => say('check', C.good, 'Everything read', link.checks ? 'Save the customer here or on the PC.' : 'Save the customer on the PC.'),
  };
}

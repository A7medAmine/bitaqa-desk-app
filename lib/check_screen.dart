import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'cards.dart';
import 'icons.dart';
import 'link.dart';
import 'review.dart';
import 'theme.dart';

/// Everything the PC read on a card, each line beside the piece of the photo it was read from. A correction goes to the
/// PC as soon as the line is left, so both always show the same.
class CheckScreen extends StatefulWidget {
  const CheckScreen({super.key, required this.link, required this.cards, required this.scan});
  final Link link;
  final Cards cards;
  final Scan scan;

  @override
  State<CheckScreen> createState() => _CheckScreenState();
}

class _CheckScreenState extends State<CheckScreen> {
  Review? _review;
  final _text = <String, TextEditingController>{};
  final _focus = <String, FocusNode>{};
  final _place = <String, GlobalKey>{};
  final _wrong = <String, String>{}; // what the PC says about a line it can't accept
  final _photos = <String, ui.Image?>{}; // null while on its way
  String? _problem;
  bool _saving = false, _loading = false;
  Future<void> _turn = Future.value(); // one correction after the other

  // The last correction may still be on its way when this screen is gone.
  late final Link _link;
  late final Cards _cards;
  late final Scan _scan;
  String? _last;

  @override
  void initState() {
    super.initState();
    _link = widget.link;
    _scan = widget.scan;
    _cards = widget.cards..addListener(_news);
    unawaited(_load());
  }

  @override
  void dispose() {
    _cards.removeListener(_news);
    for (final c in _text.values) {
      c.dispose();
    }
    for (final f in _focus.values) {
      f.dispose();
    }
    for (final p in _photos.values) {
      p?.dispose();
    }
    super.dispose();
  }

  /// The PC saved or deleted it meanwhile, or something changed there.
  void _news() {
    if (!mounted || _saving) return;
    if (_scan.ended) return Navigator.of(context).popUntil((r) => r.isFirst);
    if (_review == null ? _problem != null && _link.ready : _review!.toCheck != _scan.toCheck) unawaited(_load());
  }

  String _why(Object e) => switch (e) {
    Refused(:final message) => message,
    Locked() => 'Bitaqa Desk is locked. Unlock it on the PC, then try again.',
    Unknown() => 'The PC does not know this scan.',
    _ => 'The PC does not answer. Nothing is lost, try again in a moment.',
  };

  Future<void> _load() async {
    if (_loading) return;
    _loading = true;
    try {
      _show(await _link.review(_scan.id));
    } on Exception catch (e) {
      if (mounted) setState(() => _problem = _why(e));
    } finally {
      _loading = false;
    }
  }

  void _show(Review r) {
    if (!mounted) return _cards.checked(_scan, r.toCheck);
    setState(() {
      for (final l in r.lines) {
        final c = _text[l.key];
        // What is being typed now is newer than what the PC knows.
        if (c == null) {
          _text[l.key] = TextEditingController(text: l.text);
        } else if (!_dirty(l.key) && !(_focus[l.key]?.hasFocus ?? false)) {
          c.text = l.text;
        }
      }
      _review = r;
      _problem = null;
    });
    _cards.checked(_scan, r.toCheck);
    for (final p in {for (final l in r.lines) l.spot?.photo}.nonNulls) {
      if (!_photos.containsKey(p)) unawaited(_picture(p));
    }
  }

  Future<void> _picture(String side) async {
    _photos[side] = null;
    try {
      final image = await decodeImageFromList(await _link.picture(_scan.id, side));
      if (mounted) {
        setState(() => _photos[side] = image);
      } else {
        image.dispose();
      }
    } on Exception catch (_) {
      _photos.remove(side); // the lines can be checked with the card itself
    }
  }

  static const _typed = {'latin', 'arabic', 'digits', 'code', 'date'};
  bool _dirty(String key) {
    final l = _review?[key];
    return l != null && _typed.contains(l.kind) && _text[key]!.text.trim() != l.text;
  }

  /// Sends one line. True when the PC accepted it.
  Future<bool> _send(String key, {Object? value, bool right = false}) {
    final done = Completer<bool>();
    _turn = _turn.then((_) async {
      try {
        final r = await _link.correct(_scan.id, changes: right ? const {} : {key: value}, right: right ? [key] : const []);
        _wrong.remove(key);
        if (!right && mounted) _text[key]?.text = r[key]?.text ?? '';
        _show(r);
        done.complete(true);
      } on Refused catch (e) {
        if (mounted) setState(() => _wrong[key] = e.message);
        done.complete(false);
      } on Exception catch (e) {
        if (mounted) setState(() => _problem = _why(e));
        done.complete(false);
      }
    });
    return done.future;
  }

  Future<bool> _leave(String key) async => !_dirty(key) || await _send(key, value: _text[key]!.text);

  FocusNode _node(String key) =>
      _focus[key] ??= () {
        final f = FocusNode();
        f.addListener(() => f.hasFocus ? null : _leave(key));
        return f;
      }();

  void _next() {
    final all = [
      for (final l in _review!.lines)
        if (l.check != null) l.key,
    ];
    if (all.isEmpty) return;
    _last = all[(all.indexOf(_last ?? '') + 1) % all.length];
    final at = _place[_last]?.currentContext;
    if (at != null) unawaited(Scrollable.ensureVisible(at, alignment: .25, duration: calm(context, 320), curve: Curves.easeOutCubic));
  }

  Future<void> _save() async {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _saving = true;
      _problem = null;
    });
    try {
      for (final key in [..._text.keys]) {
        if (await _leave(key)) continue;
        final at = _place[key]?.currentContext;
        if (at != null && at.mounted) unawaited(Scrollable.ensureVisible(at, alignment: .25, duration: const Duration(milliseconds: 300)));
        return;
      }
      await _turn;
      await _link.save(_scan.id);
      unawaited(HapticFeedback.mediumImpact());
      _cards.saved(_scan);
      if (mounted) Navigator.pop(context);
    } on Exception catch (e) {
      if (mounted) setState(() => _problem = _why(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _pick(Line l) async {
    FocusManager.instance.primaryFocus?.unfocus();
    try {
      final places = await _link.places();
      if (!mounted) return;
      final home = l.key.startsWith('res'), wilaya = _review![home ? 'res_wilaya' : 'birth_wilaya']?.code;
      final list = l.kind == 'wilaya' ? places.wilayas : places.of(wilaya);
      final found = await showModalBottomSheet<Place>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) => _Pick(l.label, list, numbers: l.kind == 'wilaya' || list.length == places.communes.length),
      );
      if (found != null) await _send(l.key, value: found.code);
    } on Exception catch (e) {
      if (mounted) setState(() => _problem = _why(e));
    }
  }

  void _enlarge(String side) {
    final image = _photos[side];
    if (image == null) return;
    unawaited(
      showDialog<void>(
        context: context,
        builder:
            (context) => Dialog.fullscreen(
              backgroundColor: C.ink,
              child: Stack(
                children: [
                  Positioned.fill(child: InteractiveViewer(maxScale: 6, child: Center(child: RawImage(image: image, fit: BoxFit.contain)))),
                  SafeArea(
                    child: IconButton(
                      tooltip: 'Back',
                      onPressed: () => Navigator.pop(context),
                      icon: const Ico('arrow-left', color: Colors.white),
                    ),
                  ),
                ],
              ),
            ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final r = _review, here = r == null ? 0 : r.toCheck - r.elsewhere;
    return PopScope(
      onPopInvokedWithResult: (gone, _) {
        if (gone && !_saving) [..._text.keys].forEach(_leave); // nothing typed is lost by going back
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark.copyWith(statusBarColor: Colors.transparent, systemNavigationBarColor: Colors.transparent),
        child: Scaffold(
          backgroundColor: C.back,
          body: SafeArea(
            bottom: false,
            child: Column(
              children: [
                _head(here),
                Expanded(
                  child:
                      r == null
                          ? Center(
                            child:
                                _problem == null
                                    ? const CircularProgressIndicator()
                                    : Padding(
                                      padding: const EdgeInsets.all(28),
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(_problem!, textAlign: TextAlign.center, style: const TextStyle(fontSize: 17, height: 1.4)),
                                          const SizedBox(height: 18),
                                          OutlinedButton(onPressed: _load, child: const Text('Try again')),
                                        ],
                                      ),
                                    ),
                          )
                          : _lines(r),
                ),
                if (r != null) _foot(r, here),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _head(int left) => Padding(
    padding: const EdgeInsets.fromLTRB(6, 6, 16, 6),
    child: Row(
      children: [
        IconButton(tooltip: 'Back', onPressed: () => Navigator.maybePop(context), icon: const Ico('arrow-left')),
        const SizedBox(width: 4),
        const Expanded(child: Text('Check the card', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700))),
        if (_review != null)
          Container(
            padding: const EdgeInsets.fromLTRB(11, 5, 12, 6),
            decoration: BoxDecoration(color: left > 0 ? C.warn : const Color(0xffe2f3ec), borderRadius: BorderRadius.circular(99)),
            child: Text(
              left > 0 ? '$left to check' : 'All checked',
              style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: left > 0 ? C.warnInk : C.good),
            ),
          ),
      ],
    ),
  );

  Widget _lines(Review r) => SingleChildScrollView(
    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
    padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (r.savedBefore)
          const Padding(
            padding: EdgeInsets.only(bottom: 10),
            child: Text('This customer is already on the PC. Saving updates them.', style: TextStyle(fontSize: 16, color: C.quiet)),
          ),
        for (final g in r.groups) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(2, 12, 2, 8),
            child: Text(g.title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          ),
          for (final l in g.lines) KeyedSubtree(key: _place[l.key] ??= GlobalKey(), child: _line(l)),
        ],
      ],
    ),
  );

  Widget _line(Line l) {
    final look = l.check != null, wrong = _wrong[l.key], spot = l.spot, photo = spot == null ? null : _photos[spot.photo];
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      decoration: BoxDecoration(
        color: look ? C.warn : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: wrong != null ? C.red : (look ? C.warnEdge : C.line)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: Text(l.label, style: TextStyle(fontSize: 15, color: look ? C.warnInk : C.quiet))),
              if (look)
                TextButton(
                  style: TextButton.styleFrom(minimumSize: const Size(48, 40), padding: const EdgeInsets.symmetric(horizontal: 10)),
                  onPressed: () => _dirty(l.key) ? _leave(l.key) : _send(l.key, right: true),
                  child: Text(
                    l.text.isEmpty ? 'Leave empty' : "It's right",
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                  ),
                ),
            ],
          ),
          if (spot != null && photo != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(0, 4, 6, 4),
              child: Semantics(
                button: true,
                label: 'Photo of this line. Tap to see the whole photo',
                child: GestureDetector(onTap: () => _enlarge(spot.photo), child: Piece(photo, spot)),
              ),
            ),
          _value(l),
          if (wrong != null || look)
            Padding(
              padding: const EdgeInsets.fromLTRB(0, 2, 6, 2),
              child: Text(wrong ?? l.check!, style: TextStyle(fontSize: 15, height: 1.3, color: wrong != null ? C.red : C.warnInk)),
            ),
        ],
      ),
    );
  }

  Widget _value(Line l) {
    const style = TextStyle(fontSize: 19, fontWeight: FontWeight.w600, color: C.ink, height: 1.3);
    if (l.kind == 'sex' || l.kind == 'yes') {
      final now = l.kind == 'yes' ? l.text == 'Yes' : l.text.characters.firstOrNull;
      final all = l.kind == 'yes' ? const [(false, 'No'), (true, 'Yes, XX/XX')] : const [('M', 'M / ذكر'), ('F', 'F / أنثى')];
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Wrap(
          spacing: 10,
          children: [
            for (final (value, name) in all)
              ChoiceChip(
                label: Text(name, style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w600)),
                selected: now == value,
                showCheckmark: false,
                selectedColor: C.blueSoft,
                backgroundColor: Colors.white,
                side: BorderSide(color: now == value ? C.blue : C.edge),
                onSelected: (_) => _send(l.key, value: value, right: now == value),
              ),
          ],
        ),
      );
    }
    if (l.kind == 'wilaya' || l.kind == 'commune') {
      return Semantics(
        button: true,
        label: l.label,
        child: InkWell(
          onTap: () => _pick(l),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(0, 8, 4, 8),
            child: Row(
              children: [
                Expanded(child: Text(l.text.isEmpty ? 'Choose' : l.text, style: l.text.isEmpty ? style.copyWith(color: C.blue) : style)),
                const Ico('chevron-right', size: 20, color: C.quiet),
              ],
            ),
          ),
        ),
      );
    }
    final arabic = l.kind == 'arabic', number = l.kind == 'digits' || l.kind == 'date';
    return Semantics(
      label: l.label,
      child: TextField(
        controller: _text[l.key],
        focusNode: _node(l.key),
        style: style,
        textDirection: arabic ? TextDirection.rtl : TextDirection.ltr,
        keyboardType: number ? (l.kind == 'date' ? TextInputType.datetime : TextInputType.number) : TextInputType.text,
        textCapitalization: arabic || l.key == 'address_fr' ? TextCapitalization.none : TextCapitalization.characters,
        // The keyboard must not learn customers' names, or "correct" them.
        autocorrect: false,
        enableSuggestions: false,
        enableIMEPersonalizedLearning: false,
        textInputAction: TextInputAction.done,
        scrollPadding: const EdgeInsets.all(90),
        decoration: InputDecoration(
          isDense: true,
          border: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(vertical: 8),
          hintText: l.key == 'birth_date' ? 'dd/mm/yyyy or the year' : (l.kind == 'date' ? 'dd/mm/yyyy' : 'Not read'),
          hintStyle: style.copyWith(color: C.edge),
        ),
        onChanged: (_) => _wrong.remove(l.key) == null ? null : setState(() {}),
        onSubmitted: (_) => l.check != null && !_dirty(l.key) && l.text.isNotEmpty ? _send(l.key, right: true) : null,
      ),
    );
  }

  Widget _foot(Review r, int left) {
    final low = MediaQuery.viewPaddingOf(context).bottom;
    return Container(
      decoration: const BoxDecoration(color: Colors.white, border: Border(top: BorderSide(color: C.line))),
      padding: EdgeInsets.fromLTRB(16, 12, 16, 12 + (MediaQuery.viewInsetsOf(context).bottom > 0 ? 0 : low)),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_problem != null || r.elsewhere > 0)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  _problem ?? '${r.elsewhere} more ${r.elsewhere == 1 ? 'line' : 'lines'} to look at on the PC.',
                  style: TextStyle(fontSize: 16, height: 1.35, color: _problem != null ? C.red : C.quiet),
                ),
              ),
            ),
          Row(
            children: [
              if (left > 0) ...[
                Expanded(child: OutlinedButton(style: snug, onPressed: _saving ? null : _save, child: const Text('Save anyway'))),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: FilledButton(
                  style: snug,
                  onPressed: _saving ? null : (left > 0 ? _next : _save),
                  child: Text(_saving ? 'Saving…' : (left > 0 ? 'Next to check' : 'Save customer')),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Two buttons beside each other.
final snug = ButtonStyle(
  minimumSize: const WidgetStatePropertyAll(Size.fromHeight(54)),
  padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 8)),
);

/// One printed line, cut from the photo of the card.
class Piece extends StatelessWidget {
  const Piece(this.photo, this.spot, {super.key});
  final ui.Image photo;
  final Spot spot;

  @override
  Widget build(BuildContext context) {
    final box = spot.shape == 0 ? spot.box : spot.box.inflate(.008).intersect(const Rect.fromLTWH(0, 0, 1, 1));
    final from = Rect.fromLTRB(box.left * photo.width, box.top * photo.height, box.right * photo.width, box.bottom * photo.height);
    return LayoutBuilder(
      builder: (context, room) {
        final shape = from.width / from.height, high = (room.maxWidth / shape).clamp(0.0, 46.0);
        return Align(
          alignment: Alignment.centerLeft,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: CustomPaint(size: Size(high * shape, high), painter: _Cut(photo, from)),
          ),
        );
      },
    );
  }
}

class _Cut extends CustomPainter {
  const _Cut(this.photo, this.from);
  final ui.Image photo;
  final Rect from;

  @override
  void paint(Canvas canvas, Size size) =>
      canvas.drawImageRect(photo, from, Offset.zero & size, Paint()..filterQuality = FilterQuality.medium);

  @override
  bool shouldRepaint(_Cut old) => old.photo != photo || old.from != from;
}

/// A wilaya or a commune, looked up by its name in either language or by its number.
class _Pick extends StatefulWidget {
  const _Pick(this.title, this.places, {required this.numbers});
  final String title;
  final List<Place> places;
  final bool numbers;

  @override
  State<_Pick> createState() => _PickState();
}

class _PickState extends State<_Pick> {
  String _want = '';

  @override
  Widget build(BuildContext context) {
    final found = Places.find(widget.places, _want);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * .82,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(widget.title, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700, height: 1.2)),
                  const SizedBox(height: 12),
                  TextField(
                    autofocus: true,
                    autocorrect: false,
                    style: const TextStyle(fontSize: 18),
                    decoration: InputDecoration(
                      hintText: 'Type a part of the name',
                      isDense: true,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    onChanged: (t) => setState(() => _want = t.trim()),
                  ),
                ],
              ),
            ),
            Expanded(
              child:
                  found.isEmpty
                      ? const Padding(padding: EdgeInsets.all(20), child: Text('Nothing with that name.', style: TextStyle(fontSize: 17)))
                      : ListView.builder(
                        itemCount: found.length,
                        itemBuilder: (context, i) {
                          final p = found[i];
                          return ListTile(
                            onTap: () => Navigator.pop(context, p),
                            title: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    widget.numbers ? '${'${p.wilaya}'.padLeft(2, '0')}  ${p.fr}' : p.fr,
                                    style: const TextStyle(fontSize: 17.5, fontWeight: FontWeight.w600),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Text(p.ar, textDirection: TextDirection.rtl, style: const TextStyle(fontSize: 17, color: C.quiet)),
                              ],
                            ),
                          );
                        },
                      ),
            ),
          ],
        ),
      ),
    );
  }
}

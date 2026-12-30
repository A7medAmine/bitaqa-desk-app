import 'package:flutter/material.dart';

/// The colours of Bitaqa Desk. Yellow only ever means "look here".
abstract final class C {
  static const ink = Color(0xff141a26);
  static const quiet = Color(0xff5b6576);
  static const edge = Color(0xffc5ccd7);
  static const line = Color(0xffe2e6ec);
  static const back = Color(0xfff4f5f7);
  static const blue = Color(0xff1d5be0);
  static const blueSoft = Color(0xffeaf1ff);
  static const warn = Color(0xfffff5d6);
  static const warnEdge = Color(0xffe3a008);
  static const warnInk = Color(0xff774e00);
  static const red = Color(0xffc4292f);
  static const good = Color(0xff0f7a55);
}

/// Width / height of an ID card.
const cardShape = 856 / 540;

ThemeData theme() {
  final base = ThemeData(
    fontFamily: 'Hyper',
    fontFamilyFallback: const ['ReadAr'],
    colorScheme: ColorScheme.fromSeed(seedColor: C.blue, primary: C.blue, surface: Colors.white, onSurface: C.ink),
    scaffoldBackgroundColor: C.ink,
    splashFactory: InkSparkle.splashFactory,
  );
  const shape = RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(12)));
  const label = TextStyle(fontFamily: 'Hyper', fontFamilyFallback: ['ReadAr'], fontSize: 17, fontWeight: FontWeight.w600);
  return base.copyWith(
    textTheme: base.textTheme.apply(bodyColor: C.ink, displayColor: C.ink),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(56), shape: shape, textStyle: label),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size.fromHeight(52),
        shape: shape,
        textStyle: label,
        foregroundColor: C.ink,
        side: const BorderSide(color: C.edge),
      ),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      showDragHandle: true,
      dragHandleColor: C.edge,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(22))),
    ),
  );
}

/// People who turn animations off in Android get none.
Duration calm(BuildContext context, int ms) => MediaQuery.disableAnimationsOf(context) ? Duration.zero : Duration(milliseconds: ms);

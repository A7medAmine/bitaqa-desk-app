import 'dart:async';
import 'dart:math';

import 'package:bitaqa/card_frame.dart';
import 'package:bitaqa/cards.dart';
import 'package:bitaqa/eye.dart';
import 'package:bitaqa/link.dart';
import 'package:bitaqa/look_screen.dart';
import 'package:bitaqa/scan_screen.dart';
import 'package:bitaqa/settings.dart';
import 'package:bitaqa/theme.dart';
import 'package:camera_platform_interface/camera_platform_interface.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'desk.dart' show jpeg;

/// A camera without a phone. Only one can be open, as on Android.
class FakeCamera extends CameraPlatform {
  final open = <int>{};
  int made = 0, taken = 0;

  @override
  Future<List<CameraDescription>> availableCameras() async => const [
    CameraDescription(name: 'back', lensDirection: CameraLensDirection.back, sensorOrientation: 90),
  ];

  @override
  Future<int> createCameraWithSettings(CameraDescription cameraDescription, MediaSettings mediaSettings) async {
    expect(open, isEmpty);
    open.add(++made);
    return made;
  }

  @override
  Stream<CameraInitializedEvent> onCameraInitialized(int cameraId) =>
      Stream.value(CameraInitializedEvent(cameraId, 1920, 1080, ExposureMode.auto, true, FocusMode.auto, true));

  @override
  Future<void> initializeCamera(int cameraId, {ImageFormatGroup imageFormatGroup = ImageFormatGroup.unknown}) async {}
  @override
  Stream<DeviceOrientationChangedEvent> onDeviceOrientationChanged() => const Stream.empty();
  @override
  Stream<CameraErrorEvent> onCameraError(int cameraId) => const Stream.empty();
  @override
  Stream<CameraClosingEvent> onCameraClosing(int cameraId) => const Stream.empty();
  @override
  Future<void> lockCaptureOrientation(int cameraId, DeviceOrientation orientation) async {}
  @override
  Future<void> setFlashMode(int cameraId, FlashMode mode) async {}
  @override
  Future<void> setFocusPoint(int cameraId, Point<double>? point) async {}
  @override
  Future<void> setExposurePoint(int cameraId, Point<double>? point) async {}
  @override
  Future<double> getMinZoomLevel(int cameraId) async => 1;
  @override
  Future<double> getMaxZoomLevel(int cameraId) async => 4;
  @override
  Future<void> setZoomLevel(int cameraId, double zoom) async {}
  @override
  Widget buildPreview(int cameraId) => Text('preview $cameraId');
  @override
  Future<XFile> takePicture(int cameraId) async {
    taken++;
    return XFile('photo.jpg');
  }

  @override
  Future<void> dispose(int cameraId) async => open.remove(cameraId);
}

void main() {
  late FakeCamera camera;
  late Link link;
  late Cards cards;
  late Settings settings;

  /// Google's scanner, while it is in front.
  Completer<Object?>? google;

  // The letters of the test font are much wider than the app's.
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final font = FontLoader('Hyper');
    for (final weight in [400, 600, 700]) {
      font.addFont(rootBundle.load('assets/fonts/Hyper-$weight.ttf'));
    }
    await font.load();
  });

  setUp(() async {
    Eye.reset();
    CameraPlatform.instance = camera = FakeCamera();
    link = Link(store: (_) async {});
    cards = Cards(link);
    SharedPreferences.setMockInitialValues({});
    settings = Settings(await SharedPreferences.getInstance());
    google = null;
  });

  /// Pictures are decoded outside the test's own clock.
  Future<void> wait(WidgetTester t) async {
    for (var i = 0; i < 12; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await t.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> open(WidgetTester t, {Size size = const Size(360, 640), double letters = 1.25}) async {
    final to = t.binding.defaultBinaryMessenger;
    to.setMockMethodCallHandler(
      const MethodChannel('bitaqa'),
      (call) async => switch (call.method) {
        'photo' => {'photo': Uint8List.fromList(jpeg), 'thumb': Uint8List.fromList(jpeg)},
        'allowed' => true,
        _ => null,
      },
    );
    to.setMockMethodCallHandler(const MethodChannel('flutter_doc_scanner'), (_) => (google = Completer()).future);
    t.view
      ..physicalSize = size * 3
      ..devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        theme: theme(),
        builder:
            (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(letters)), child: child!),
        home: ScanScreen(link: link, cards: cards, settings: settings),
      ),
    );
    await wait(t);
  }

  final shutter = find.byWidgetPredicate((w) => w is Semantics && w.properties.label == 'Take the photo'),
      preview = find.textContaining('preview');
  final outline = find.byWidgetPredicate((w) => w is CustomPaint && w.painter is Ghost);
  Future<void> tap(WidgetTester t, Finder what) async {
    await t.tap(what);
    await wait(t);
  }

  testWidgets('a photo is only used when the person wants it', (t) async {
    await open(t);
    await tap(t, shutter);
    expect((find.byType(LookScreen).evaluate().length, cards.now.shots.length), (1, 0));
    await tap(t, find.text('Retake'));
    expect((find.byType(LookScreen).evaluate().length, cards.now.shots.length, cards.step), (0, 0, Side.front));

    await tap(t, shutter);
    await t.binding.handlePopRoute(); // Android's back button
    await wait(t);
    expect((find.byType(LookScreen).evaluate().length, cards.now.shots.length), (0, 0));

    await tap(t, shutter);
    await tap(t, find.text('Use photo'));
    expect((find.byType(LookScreen).evaluate().length, cards.now.shots.keys.single, cards.step), (0, Side.front, Side.back));
    expect((camera.taken, camera.made), (3, 1)); // the camera stayed open all the time
  });

  testWidgets('the camera shows while the document scanner is on, and makes room for it', (t) async {
    await open(t);
    expect((preview.evaluate().length, outline.evaluate().length), (1, 1));
    settings.scanner = true;
    await wait(t);
    expect((preview.evaluate().length, outline.evaluate().length), (1, 0));

    await tap(t, shutter);
    expect((google != null, camera.open.length), (true, 0));
    expect(find.text('One moment…'), findsOneWidget);
    google!.complete(null); // left without a photo
    await wait(t);
    expect((preview.evaluate().length, find.byType(LookScreen).evaluate().length), (1, 0));

    await tap(t, shutter);
    google!.complete({
      'images': ['file:///scan.jpg'],
      'count': 1,
    });
    await wait(t);
    expect((find.byType(LookScreen).evaluate().length, cards.now.shots.length, camera.open.length), (1, 0, 1));
    await tap(t, find.text('Use photo'));
    expect((cards.now.shots.keys.single, preview.evaluate().length), (Side.front, 1));
    expect(camera.taken, 0);
  });

  testWidgets('the camera comes back when the document scanner does not open', (t) async {
    settings.scanner = true;
    await open(t);
    expect(preview, findsOneWidget);
    await tap(t, shutter);
    google!.completeError(PlatformException(code: 'SCAN_FAILED'));
    await wait(t);
    expect(find.textContaining('The document scanner does not open'), findsOneWidget);
    expect(preview, findsOneWidget);
  });

  testWidgets('a photo never ends up with the next customer', (t) async {
    await open(t);
    await tap(t, shutter);
    cards.now.shots[Side.front] = Shot(null, jpeg);
    cards.next();
    await tap(t, find.text('Use photo'));
    expect((cards.now.shots.length, cards.past.single.shots.length), (0, 1));
    expect(find.textContaining('This photo was not sent'), findsOneWidget);
  });

  testWidgets('taking a side again stops the change to the next customer', (t) async {
    for (final side in [Side.front, Side.back]) {
      cards.now.shots[side] = Shot(null, jpeg)..way = Way.read;
    }
    final scan = cards.now;
    cards.saved(scan);
    cards.again(Side.front);
    await t.pump(const Duration(seconds: 3));
    expect((cards.now, cards.step), (scan, Side.front));
  });
}

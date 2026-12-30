import 'dart:typed_data';

import 'package:flutter_doc_scanner/flutter_doc_scanner.dart';

import 'native.dart';

/// The document scanner can't open on this phone.
class NoScanner implements Exception {
  const NoScanner();
}

/// Google's document scanner: it finds the edges, cuts the card out and straightens it. One page, and nothing to edit
/// but the corners; the colours are made clearer here. Null when the person left it.
Future<(Uint8List, Uint8List)?> scan({required bool card}) async {
  final ImageScanResult? found;
  try {
    found = await FlutterDocScanner().getScannedDocumentAsImages(page: 1, useAutomaticSinglePictureProcessing: true);
  } on DocScanException catch (_) {
    throw const NoScanner();
  }
  final path = found?.images.firstOrNull;
  return path == null ? null : Native.photo(path, clear: true, margin: card);
}

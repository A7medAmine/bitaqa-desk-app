# Bitaqa for Android

The phone side of [Bitaqa Desk](../bitaqa-desk). It photographs ID cards, driving licences and deposit receipts, and the
PC reads them. Pair it once; after that it connects by itself.

## Use

1. Get the APK from [Releases](https://github.com/A7medAmine/bitaqa-desk-app/releases/latest) on the phone and open it. Android asks to allow installing from this source.
2. On the PC, open Bitaqa Desk → Scan. Point the phone at the QR code.
3. Take the front, then the back. Each photo is shown first: **Use photo** sends it to the PC, **Retake** throws it away. A photo
   that was already sent can be taken again by tapping it at the bottom. Press **Check and save** to compare each line with the card, correct it and save the
   customer from the phone, or do it on the PC. The phone gets ready for the next customer by itself.

The label at the top left shows whether the PC is there. If the PC is off or locked, keep taking photos: they wait on the
phone and go when it is back. No Wi-Fi? Plug in the cable and run `usb-phone.bat` on the PC.

**Settings** (the wheel at the top right):

- *Card outline on the camera*: without it, the whole picture is sent and the PC finds the card on it.
- *Document scanner*: Google's scanner opens when you press the button, takes the photo, finds the edges and cuts the card
  out. Until then the app's own camera shows the picture. Only the corners can be changed by hand. The app then makes the
  contrast clearer.

Bitaqa Desk on the PC must be the version from December 2026 or newer. An older one is told apart by its QR code. If it can't
let the phone check the lines yet, the app only takes photos.

## How it connects

- The QR code is `https://<address>:8778/p/<token>#<print>`. The print is the start of the SHA-256 of the PC's
  certificate. The app talks to that certificate only, wherever the PC is on the network.
- To find the PC it tries the last address and the USB cable, calls out on UDP 8778, then tries every address of the
  network.
- Every 2.5 seconds, while it is open, it asks `/hello`: is the PC locked, is the browser extension open, what became of
  the scans sent from this phone. The answer never holds a name or a number from a card.
- **Check and save** asks for the lines of that one scan (`/scan/<its name>`), as long as it is open on the PC. Once it is saved the
  phone can't read it any more. Saved customers, phone numbers, e-mail addresses and passwords never come to the phone.
- Photos are in memory only, for 2 hours at most. The camera and the document scanner write a file first; it is deleted as soon
  as it was read. Only the link to the PC and the settings are kept, and they are not in Android's backup.
- The document scanner is a part of Google Play services. Google says it works on the phone itself; the app has no say in what
  Play services sends about its own use. It is off until someone turns it on.

## Code

| File | |
| --- | --- |
| `lib/link.dart` | pairing, finding the PC, sending |
| `lib/cards.dart` | which photo comes next, the queue |
| `lib/eye.dart`, `lib/scanner.dart` | the camera, and Google's document scanner |
| `lib/look_screen.dart` | the photo just taken: use it or take it again |
| `lib/review.dart`, `lib/check_screen.dart` | the lines the PC read, and the screen to correct them |
| `lib/settings.dart` | what is chosen in Settings |
| `lib/scan_screen.dart`, `lib/pair_screen.dart`, `lib/sheets.dart` | the other screens |
| `android/.../MainActivity.kt` | cutting and clearing photos, reading QR codes, choosing the Wi-Fi |

`flutter test` starts the real desktop server from `../bitaqa-desk` (or the folder in `BITAQA_DESK`) with pretended card
reading. Its `install.bat` must have been run once.

`flutter build apk --release --target-platform android-arm,android-arm64` makes the APK.

## Release

GitHub tests and builds every push to `main` and every pull request (`.github/workflows/release.yml`). To publish a version,
raise both numbers of `version:` in `pubspec.yaml` (`1.1.0+2`), push that to `main`, then push a tag with the same version. The
text of the tag becomes the notes of the release:

```
git tag -a v1.1.0 -m "What is new"
git push origin v1.1.0
```

The signing key is in two secrets of the repository: `KEYSTORE_BASE64` is `android/bitaqa.jks` in base64, `KEY_PROPERTIES` is the
text of `android/key.properties`.

**Keep `android/bitaqa.jks` and `android/key.properties` somewhere safe.** They sign the app and are not in git. Without
them a new version can't be installed over the old one.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

/// Where the desktop app is. Its own Python runs it, so its install.bat must have been run once.
final folder = Platform.environment['BITAQA_DESK'] ?? '../bitaqa-desk';
final python = File('$folder/.venv/Scripts/python.exe').absolute.path;
final Object? missing = File(python).existsSync() ? null : 'Bitaqa Desk is not in $folder';

/// The smallest photo the desk can open.
final Uint8List jpeg = base64Decode(
  '/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDABsSFBcUERsXFhceHBsgKEIrKCUlKFE6PTBCYFVlZF9VXVtqeJmBanGQc1tdhbWGkJ6jq62rZ4C8ybqmx5moq6T/2wBDARweHigjKE4rK06kbl1upKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKT/wAARCAAIAAgDASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl8RcYGRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk5ebn6Onq8vP09fb3+Pn6/9oADAMBAAIRAxEAPwDmaKKKAP/Z',
);

/// A real Bitaqa Desk, see pc.py.
class Desk {
  Desk._(this._process, this._data);
  final Process _process;
  final Directory _data;
  late final StreamIterator<Map<String, dynamic>> _answers;
  late final Map<String, dynamic> about;

  static Future<Desk> open() async {
    final data = await Directory.systemTemp.createTemp('bitaqa');
    final port = 20000 + Random().nextInt(20000);
    final process = await Process.start(
      python,
      ['test/pc.py', Directory(folder).absolute.path, data.path, '$port'],
      environment: {'PYTHONIOENCODING': 'utf-8'},
    );
    unawaited(stderr.addStream(process.stderr));
    final desk = Desk._(process, data);
    desk._answers = StreamIterator(
      process.stdout.transform(utf8.decoder).transform(const LineSplitter()).map((l) => jsonDecode(l) as Map<String, dynamic>),
    );
    await desk._answers.moveNext();
    desk.about = desk._answers.current;
    return desk;
  }

  Future<Map<String, dynamic>> tell(String command) async {
    _process.stdin.writeln(command);
    await _process.stdin.flush();
    await _answers.moveNext();
    return _answers.current;
  }

  Future<void> close() async {
    await _process.stdin.close(); // python.exe of a venv starts another one, so killing it is not enough
    await _process.exitCode;
    await _data.delete(recursive: true);
  }
}

/// Waits until [ready], or fails after 8 seconds.
Future<void> until(bool Function() ready, {String what = 'it'}) async {
  final end = DateTime.now().add(const Duration(seconds: 8));
  while (!ready()) {
    if (DateTime.now().isAfter(end)) throw TimeoutException('$what never happened');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

import 'package:shared_preferences/shared_preferences.dart';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:ai_app_factory/models/project_file.dart';
import 'package:ai_app_factory/services/compat_gate.dart';

Uint8List _fakePng(int w, int h) {
  final b = Uint8List(24);
  b.setRange(0, 8, [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
  b[16] = (w >> 24) & 0xFF;
  b[17] = (w >> 16) & 0xFF;
  b[18] = (w >> 8) & 0xFF;
  b[19] = w & 0xFF;
  b[20] = (h >> 24) & 0xFF;
  b[21] = (h >> 16) & 0xFF;
  b[22] = (h >> 8) & 0xFF;
  b[23] = h & 0xFF;
  return b;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues(<String, Object>{});
  test('reads PNG header dimensions accurately', () {
    expect(Modernizer.readPngDimensions(_fakePng(1024, 1024)), (1024, 1024));
    expect(Modernizer.readPngDimensions(_fakePng(256, 512)), (256, 512));
  });

  test('warns on small or non-square icon without modifying files', () {
    final files = [
      ProjectFile('assets/icon.png', _fakePng(256, 256)),
    ];
    expect(Modernizer.checkIconDimensions(files).length, 1);
    final ok = [
      ProjectFile('assets/icon.png', _fakePng(512, 512)),
    ];
    expect(Modernizer.checkIconDimensions(ok), isEmpty);
  });

  test('registers existing unregistered assets/ file in pubspec.yaml', () {
    final files = [
      ProjectFile.text('pubspec.yaml', 'name: demo\nflutter:\n  uses-material-design: true\n'),
      ProjectFile('assets/icon.png', _fakePng(512, 512)),
    ];
    final (out, changes) = Modernizer.apply(files);
    final pub = out.firstWhere((f) => f.path == 'pubspec.yaml').text;
    expect(pub, contains('assets/icon.png'));
    expect(changes.any((c) => c.contains('pubspec.yaml')), isTrue);
  });
}

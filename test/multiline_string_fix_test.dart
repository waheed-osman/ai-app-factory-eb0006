import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ai_app_factory/models/project_file.dart';
import 'package:ai_app_factory/services/compat_gate.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues(<String, Object>{});
  test('Modernizer escapes literal newlines inside single-quoted strings', () {
    final files = [
      ProjectFile.text(
        'lib/screens/sample.dart',
        "final msg = 'سطر أول\nسطر ثاني\nسطر ثالث';\n",
      ),
    ];
    final (out, changed) = Modernizer.apply(files);
    expect(changed, contains('lib/screens/sample.dart'));
    expect(out.first.text, r"final msg = 'سطر أول\nسطر ثاني\nسطر ثالث';" '\n');
  });

  test('Modernizer escapes literal newlines inside double-quoted strings', () {
    final files = [
      ProjectFile.text(
        'lib/screens/sample.dart',
        'final msg = "line one\nline two";\n',
      ),
    ];
    final (out, changed) = Modernizer.apply(files);
    expect(changed, contains('lib/screens/sample.dart'));
    expect(out.first.text, 'final msg = "line one\\nline two";\n');
  });

  test('Modernizer leaves triple-quoted strings, comments, and single-line strings untouched', () {
    const src = "/// comment with 'quote\n"
        "final multi = '''\nhello\nworld\n''';\n"
        "final ok = 'single line';\n";
    final files = [ProjectFile.text('lib/screens/sample.dart', src)];
    final (out, changed) = Modernizer.apply(files);
    expect(changed, isEmpty);
    expect(out.first.text, src);
  });

  test('Modernizer leaves truly unclosed strings untouched when no closing quote is nearby', () {
    const src = "final broken = 'no closing quote here\n"
        "final a = 1;\nfinal b = 2;\nfinal c = 3;\nfinal d = 4;\n";
    final files = [ProjectFile.text('lib/screens/sample.dart', src)];
    final (out, changed) = Modernizer.apply(files);
    expect(changed, isEmpty);
    expect(out.first.text, src);
  });
}

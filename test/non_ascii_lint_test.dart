import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ai_app_factory/models/project_file.dart';
import 'package:ai_app_factory/services/code_lint.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues(<String, Object>{});
  test('ignores Arabic inside strings and comments', () {
    final files = [
      ProjectFile.text('lib/a.dart', '''
// تعليق عربي سليم
void main() {
  final s = 'مرحبا بالعالم';
  print(s);
}
'''),
    ];
    expect(CodeLint.nonAsciiIssues(files), isEmpty);
  });

  test('detects stray non-ASCII outside strings and comments', () {
    final files = [
      ProjectFile.text('lib/bad.dart', "void f() { final x = 값1; print(x); }"),
    ];
    final hits = CodeLint.nonAsciiIssues(files);
    expect(hits.length, 1);
    expect(hits.first.file, 'lib/bad.dart');
  });
}

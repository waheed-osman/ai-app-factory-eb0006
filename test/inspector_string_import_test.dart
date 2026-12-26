import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ai_app_factory/models/project_file.dart';
import 'package:ai_app_factory/services/project_inspector.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues(<String, Object>{});
  test('import داخل نص ثلاثي في ملف اختبار لا يُعدّ ملفاً ناقصاً', () {
    final files = [
      ProjectFile.text('pubspec.yaml', 'name: demo\n'),
      ProjectFile.text('lib/main.dart', "import 'package:flutter/material.dart';\nvoid main() {}\n"),
      ProjectFile.text(
        'test/x_test.dart',
        "import 'package:flutter_test/flutter_test.dart';\n\nvoid main() {\n  final s = '''\nimport 'google_drive_sync.dart';\nclass A {}\n''';\n}\n",
      ),
    ];
    final f = ProjectInspector.inspect(files);
    expect(f.where((e) => (e.target ?? '').contains('google_drive_sync')), isEmpty);
  });

  test('import حقيقي ناقص في رأس الملف ما زال يُكتشف', () {
    final files = [
      ProjectFile.text('pubspec.yaml', 'name: demo\n'),
      ProjectFile.text('lib/main.dart', "import 'missing.dart';\nvoid main() {}\n"),
    ];
    final f = ProjectInspector.inspect(files);
    expect(f.any((e) => e.target == 'lib/missing.dart'), isTrue);
  });
}

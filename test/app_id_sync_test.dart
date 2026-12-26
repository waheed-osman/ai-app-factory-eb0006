import 'package:shared_preferences/shared_preferences.dart';
import 'package:ai_app_factory/models/project_file.dart';
import 'package:ai_app_factory/services/compat_gate.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues(<String, Object>{});
  test('syncs applicationId in build.gradle.kts from tool/app_id.txt', () {
    final files = [
      ProjectFile.text('tool/app_id.txt', 'com.lawyer.agenda\n'),
      ProjectFile.text(
        'android/app/build.gradle.kts',
        'android {\n    namespace = "com.example.lawyer_agenda"\n    defaultConfig {\n        applicationId = "com.example.lawyer_agenda"\n    }\n}\n',
      ),
    ];
    final (out, changes) = Modernizer.apply(files);
    final gradle = out.firstWhere((f) => f.path == 'android/app/build.gradle.kts').text;
    expect(gradle, contains('applicationId = "com.lawyer.agenda"'));
    expect(gradle, contains('namespace = "com.example.lawyer_agenda"'));
    expect(changes.any((c) => c.contains('applicationId=com.lawyer.agenda')), isTrue);
  });

  test('syncs applicationId in Groovy build.gradle from tool/app_id.txt', () {
    final files = [
      ProjectFile.text('tool/app_id.txt', 'com.waheed.sample'),
      ProjectFile.text(
        'android/app/build.gradle',
        'android {\n    defaultConfig {\n        applicationId "com.example.sample"\n    }\n}\n',
      ),
    ];
    final (out, _) = Modernizer.apply(files);
    final gradle = out.firstWhere((f) => f.path == 'android/app/build.gradle').text;
    expect(gradle, contains('applicationId "com.waheed.sample"'));
  });

  test('ignores com.example.* in tool/app_id.txt', () {
    final files = [
      ProjectFile.text('tool/app_id.txt', 'com.example.bad'),
      ProjectFile.text(
        'android/app/build.gradle.kts',
        'defaultConfig { applicationId = "com.lawyer.agenda" }',
      ),
    ];
    final (out, changes) = Modernizer.apply(files);
    final gradle = out.firstWhere((f) => f.path == 'android/app/build.gradle.kts').text;
    expect(gradle, contains('applicationId = "com.lawyer.agenda"'));
    expect(changes, isEmpty);
  });
}

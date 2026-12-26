import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ai_app_factory/models/project_file.dart';
import 'package:ai_app_factory/services/secret_scanner.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues(<String, Object>{});
  test('plain debug.keystore is allowed, upload keys are blocked', () {
    final files = [
      ProjectFile.text('debug.keystore', 'x'),
      ProjectFile.text('android/app/upload.jks', 'x'),
      ProjectFile.text('android/key.properties', 'x'),
    ];
    final blocked = SecretScanner.findForbiddenKeyFiles(files);
    expect(blocked, containsAll(['android/app/upload.jks', 'android/key.properties']));
    expect(blocked, isNot(contains('debug.keystore')));
  });
}

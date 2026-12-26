import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ai_app_factory/models/project_file.dart';
import 'package:ai_app_factory/services/secret_scanner.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues(<String, Object>{});
  test('allows tool/factory.keystore and debug.keystore.base64', () {
    final files = [
      ProjectFile.text('tool/factory.keystore', 'dummy'),
      ProjectFile.text('debug.keystore.base64', 'dummy'),
    ];
    expect(SecretScanner.findForbiddenKeyFiles(files), isEmpty);
  });

  test('blocks private jks, key.properties, and custom keystore', () {
    final files = [
      ProjectFile.text('android/upload.jks', 'x'),
      ProjectFile.text('android/key.properties', 'x'),
      ProjectFile.text('secrets/prod.keystore', 'x'),
      ProjectFile.text('tool/factory.keystore', 'x'),
    ];
    final hits = SecretScanner.findForbiddenKeyFiles(files);
    expect(hits, containsAll(['android/upload.jks', 'android/key.properties', 'secrets/prod.keystore']));
    expect(hits, isNot(contains('tool/factory.keystore')));
  });
}

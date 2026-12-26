import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ai_app_factory/services/factory_pipeline.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues(<String, Object>{});
  test('detects transient Windows Defender / errno 32 file lock', () {
    expect(
      FactoryPipeline.isTransientPcFileLock(
          'PathAccessException: Cannot delete file (OS Error: The process cannot access the file because it is being used by another process, errno = 32)'),
      isTrue,
    );
    expect(
      FactoryPipeline.isTransientPcFileLock(
          'برنامج آخر (غالباً Windows Defender) يقفل ملفات فلاتر أثناء التحميل'),
      isTrue,
    );
  });

  test('ignores normal Dart/Gradle compile errors', () {
    expect(
      FactoryPipeline.isTransientPcFileLock('Error: Expected ; after this.'),
      isFalse,
    );
  });
}

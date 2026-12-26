import 'package:shared_preferences/shared_preferences.dart';
import 'package:ai_app_factory/models/project_file.dart';
import 'package:ai_app_factory/services/known_good_pubspec.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues(<String, Object>{});
  const good = '''
name: my_app
dependencies:
  flutter:
    sdk: flutter
  intl: ^0.19.0
  excel: '>=2.1.0 <4.0.0'
dev_dependencies:
  flutter_lints: ^3.0.0
''';
  const now = '''
name: my_app
dependencies:
  flutter:
    sdk: flutter
  intl: ^0.20.2
  excel: ^4.0.6
  newpkg: ^1.0.0
dev_dependencies:
  flutter_lints: ^3.0.0
''';

  test('يعيد إصدارات الحزم التي نجحت ويترك الجديدة', () {
    final (out, changes) = KnownGoodPubspec.apply([ProjectFile.text('pubspec.yaml', now)], good);
    final t = out.first.text;
    expect(t, contains('intl: ^0.19.0'));
    expect(t, contains("excel: '>=2.1.0 <4.0.0'"));
    expect(t, contains('newpkg: ^1.0.0'));
    expect(changes.length, 2);
  });

  test('التعليق factory:allow-upgrade يعطل الحماية', () {
    final (out, changes) =
        KnownGoodPubspec.apply([ProjectFile.text('pubspec.yaml', '# factory:allow-upgrade\n$now')], good);
    expect(changes, isEmpty);
    expect(out.first.text, contains('intl: ^0.20.2'));
  });

  test('keyOf', () {
    expect(KnownGoodPubspec.keyOf(good), 'my_app');
    expect(KnownGoodPubspec.keyOf('::bad'), isNull);
  });
}

import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ai_app_factory/models/project_file.dart';
import 'package:ai_app_factory/services/compat_gate.dart';
import 'package:ai_app_factory/services/failure_analyzer.dart';
import 'package:ai_app_factory/services/secret_scanner.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues(<String, Object>{});
  test('SecretScanner ignores _pref* key-name constants', () {
    final files = [
      ProjectFile.text(
        'lib/services/google_sync.dart',
        "static const String _prefWinClientSecret = 'google_sync_win_client_secret';",
      ),
    ];
    expect(SecretScanner.scan(files), isEmpty);
  });

  test('FailureAnalyzer explains MissingPluginException for google_sign_in on Windows', () {
    final r = FailureAnalyzer.analyze(
        'MissingPluginException(No implementation found for method init on channel plugins.flutter.io/google_sign_in)');
    expect(r.title, contains('google_sign_in'));
    expect(r.title, contains('ويندوز'));
  });

  test('Modernizer detects google_sign_in without Windows OAuth loopback and injects helper', () {
    final files = [
      ProjectFile.text('pubspec.yaml', '''
name: sample
dependencies:
  google_sign_in: ^6.2.2
  url_launcher: ^6.3.0
  http: ^1.2.2
  shared_preferences: ^2.3.2
'''),
      ProjectFile.text('lib/sync.dart', 'import "package:google_sign_in/google_sign_in.dart";'),
    ];
    expect(Modernizer.needsWindowsGoogleOAuth(files), isTrue);
    final (out, added) = Modernizer.ensureWindowsGoogleOAuthHelper(files);
    expect(added, isTrue);
    expect(out.any((f) => f.path == 'lib/services/win_google_oauth.dart'), isTrue);
    expect(Modernizer.needsWindowsGoogleOAuth(out), isFalse);
  });
}

import 'package:shared_preferences/shared_preferences.dart';
import 'package:ai_app_factory/services/failure_analyzer.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues(<String, Object>{});
  test('classifies non-ASCII identifier error as Dart instead of Gradle', () {
    const log = "FAILURE: Build failed with an exception.\n"
        "* What went wrong:\n"
        "Execution failed for task ':app:compileFlutterBuildRelease'.\n"
        "lib/widgets/audio_player_widget.dart:13:14: Error: The non-ASCII character '값' (U+AC12) can't be used in identifiers, only in strings and comments.\n";
    final diag = FailureAnalyzer.analyze(log);
    expect(diag.category, 'dart');
    expect(diag.title, contains('Dart'));
    expect(diag.title.contains('Gradle'), isFalse);
  });
}

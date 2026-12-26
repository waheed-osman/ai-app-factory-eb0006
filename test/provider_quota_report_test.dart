import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ai_app_factory/services/failure_analyzer.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues(<String, Object>{});
  test('Codemagic quota failure is not reported as a GitHub account problem', () {
    final r = FailureAnalyzer.analyze(
        '⛔[APK] انتهت الدقائق المجانية على Codemagic (أو الحساب يحتاج تفعيل الدفع) - [402] Billing error, please check your billing settings or contact support');
    expect(r.title, contains('مزوّد البناء السحابي البديل'));
    expect(r.title, isNot(contains('دقائق Actions')));
  });

  test('real GitHub errors still map to the GitHub rule', () {
    final r = FailureAnalyzer.analyze('⛔[APK] HTTP 403 Resource not accessible');
    expect(r.title, contains('GitHub'));
  });
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../providers/projects_controller.dart';
import 'projects_backup.dart';

/// نتيجة عملية مزامنة Drive (رفع أو استعادة).
class GoogleSyncResult {
  const GoogleSyncResult({required this.ok, required this.message});
  final bool ok;
  final String message;
}

/// تسجيل الدخول بحساب Google ومزامنة المشروعات عبر Google Drive AppData (مخفي وخاص بالتطبيق).
/// يدعم أندرويد/iOS/الويب عبر google_sign_in، وويندوز ديسكتوب عبر OAuth 2.0 Loopback في المتصفح.
/// لا يحفظ أي client_secret أو Tokens داخل الكود — تُخزَّن محلياً على الجهاز فقط.
class GoogleSyncService {
  GoogleSyncService._();

  static const String _scopeDriveAppData = 'https://www.googleapis.com/auth/drive.appdata';
  static const String _backupFileName = 'ai_app_factory_backup.zip';
  static const String _prefLastSync = 'google_sync_last_at';

  // إعدادات OAuth لديسكتوب ويندوز (محلية فقط على الجهاز)
  static const String _prefWinClientId = 'google_sync_win_client_id';
  static const String _prefWinClientSecret = 'google_sync_win_client_secret';
  static const String _prefWinAccessToken = 'google_sync_win_access_token';
  static const String _prefWinRefreshToken = 'google_sync_win_refresh_token';
  static const String _prefWinExpiryMs = 'google_sync_win_expiry_ms';
  static const String _prefWinEmail = 'google_sync_win_email';

  static final GoogleSignIn _signIn = GoogleSignIn(
    scopes: const <String>['email', _scopeDriveAppData],
  );

  static bool get isWindowsDesktop => !kIsWeb && Platform.isWindows;

  static GoogleSignInAccount? get currentUser => _signIn.currentUser;

  /// إرجاع البريد الإلكتروني للحساب النشط (على أندرويد أو ويندوز).
  static Future<String?> currentEmail() async {
    if (isWindowsDesktop) {
      final prefs = await SharedPreferences.getInstance();
      final email = prefs.getString(_prefWinEmail);
      final rt = prefs.getString(_prefWinRefreshToken);
      final at = prefs.getString(_prefWinAccessToken);
      if ((email ?? '').isNotEmpty && ((rt ?? '').isNotEmpty || (at ?? '').isNotEmpty)) {
        return email;
      }
      return null;
    }
    return _signIn.currentUser?.email;
  }

  /// هل إعداد OAuth الخاص بويندوز محفوظ على هذا الجهاز؟
  static Future<bool> hasWindowsOAuthConfig() async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getString(_prefWinClientId) ?? '').trim().isNotEmpty;
  }

  /// حفظ معرّف OAuth لتطبيق سطح المكتب (Desktop app) من Google Cloud محلياً فقط على ويندوز.
  static Future<void> saveWindowsOAuthConfig({
    required String clientId,
    String clientSecret = '',
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefWinClientId, clientId.trim());
    await prefs.setString(_prefWinClientSecret, clientSecret.trim());
  }

  /// محاولة استعادة جلسة Google السابقة بدون إظهار نافذة دخول.
  static Future<String?> restoreSessionEmail() async {
    if (isWindowsDesktop) {
      return currentEmail();
    }
    try {
      final acc = await _signIn.signInSilently();
      return acc?.email;
    } catch (_) {
      return null;
    }
  }

  static Future<GoogleSignInAccount?> restoreSession() async {
    if (isWindowsDesktop) return null;
    try {
      return await _signIn.signInSilently();
    } catch (_) {
      return null;
    }
  }

  /// تسجيل الدخول التفاعلي بحساب Google (أندرويد/iOS/الويب أو ويندوز عبر المتصفح).
  static Future<String> signInGetEmail() async {
    if (isWindowsDesktop) {
      return _signInWindowsLoopback();
    }
    final account = await signIn();
    return account.email;
  }

  static Future<GoogleSignInAccount> signIn() async {
    if (isWindowsDesktop) {
      throw Exception('استخدم مسار تسجيل الدخول عبر المتصفح على ويندوز.');
    }
    try {
      final account = await _signIn.signIn();
      if (account == null) {
        throw Exception('تم إلغاء تسجيل الدخول.');
      }
      return account;
    } catch (e) {
      final msg = e.toString();
      if (msg.contains('ApiException: 10') || msg.contains('DEVELOPER_ERROR') || msg.contains('sign_in_failed')) {
        throw Exception(
          'إعداد Google Cloud غير مكتمل لهذا التطبيق بعد. '
          'سجّل اسم الحزمة (com.example.ai_app_factory) وبصمة SHA-1 في Google Cloud Console ثم أعد المحاولة.',
        );
      }
      rethrow;
    }
  }

  /// فتح متصفح ويندوز لإتمام OAuth 2.0 Loopback وحفظ الجلسة محلياً.
  static Future<String> _signInWindowsLoopback() async {
    final prefs = await SharedPreferences.getInstance();
    final clientId = (prefs.getString(_prefWinClientId) ?? '').trim();
    final clientSecret = (prefs.getString(_prefWinClientSecret) ?? '').trim();
    if (clientId.isEmpty) {
      throw Exception('أدخل Desktop OAuth Client ID أولاً من زر «إعداد دخول ويندوز».');
    }

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final redirectUri = 'http://127.0.0.1:${server.port}/oauth2callback';
    final rnd = Random.secure();
    final state = List<int>.generate(16, (_) => rnd.nextInt(256)).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    final authUri = Uri.https('accounts.google.com', '/o/oauth2/v2/auth', {
      'client_id': clientId,
      'redirect_uri': redirectUri,
      'response_type': 'code',
      'scope': 'email profile $_scopeDriveAppData',
      'access_type': 'offline',
      'prompt': 'consent',
      'state': state,
    });

    try {
      // لا نستخدم cmd /c start: علامة & في الرابط كانت ستقطعه عند أول معامل.
      final opened = await launchUrl(authUri, mode: LaunchMode.externalApplication);
      if (!opened) throw Exception('browser');
    } catch (_) {
      await server.close(force: true);
      throw Exception('تعذّر فتح المتصفح لإتمام تسجيل الدخول.');
    }

    String? code;
    String? oauthErr;
    try {
      await for (final req in server.timeout(const Duration(minutes: 3))) {
        if (req.uri.path == '/oauth2callback') {
          code = req.uri.queryParameters['code'];
          oauthErr = req.uri.queryParameters['error'];
          if (req.uri.queryParameters['state'] != state) {
            code = null;
            oauthErr ??= 'state_mismatch';
          }
          req.response.statusCode = 200;
          req.response.headers.contentType = ContentType.html;
          req.response.write(
            oauthErr != null
                ? '<!doctype html><html dir="rtl" lang="ar"><meta charset="utf-8"><body style="font-family:sans-serif;text-align:center;padding:40px"><h2>تم إلغاء تسجيل الدخول</h2><p>يمكنك إغلاق هذه الصفحة والرجوع للتطبيق.</p></body></html>'
                : '<!doctype html><html dir="rtl" lang="ar"><meta charset="utf-8"><body style="font-family:sans-serif;text-align:center;padding:40px"><h2>تم تسجيل الدخول بنجاح</h2><p>يمكنك إغلاق هذه الصفحة والرجوع لمصنع التطبيقات.</p></body></html>',
          );
          await req.response.close();
          break;
        } else {
          req.response.statusCode = 404;
          await req.response.close();
        }
      }
    } on TimeoutException {
      throw Exception('انتهى وقت انتظار تسجيل الدخول من المتصفح (3 دقائق).');
    } finally {
      await server.close(force: true);
    }

    if (oauthErr != null || code == null || code.isEmpty) {
      throw Exception('لم يكتمل تسجيل الدخول عبر المتصفح${oauthErr == null ? '' : ' ($oauthErr)'}.');
    }

    final body = <String, String>{
      'code': code,
      'client_id': clientId,
      'redirect_uri': redirectUri,
      'grant_type': 'authorization_code',
    };
    if (clientSecret.isNotEmpty) {
      body['client_secret'] = clientSecret;
    }

    final tokenRes = await http
        .post(Uri.https('oauth2.googleapis.com', '/token'), body: body)
        .timeout(const Duration(seconds: 20));
    if (tokenRes.statusCode != 200) {
      throw Exception('فشل تبادل رمز الدخول مع Google (HTTP ${tokenRes.statusCode}). تأكد من Client ID / Client Secret.');
    }

    final tok = jsonDecode(utf8.decode(tokenRes.bodyBytes)) as Map<String, dynamic>;
    final accessToken = '${tok['access_token'] ?? ''}';
    final refreshToken = '${tok['refresh_token'] ?? ''}';
    final expiresIn = (tok['expires_in'] as num?)?.toInt() ?? 3600;
    if (accessToken.isEmpty) {
      throw Exception('لم يُرجع Google رمز وصول صالح.');
    }

    final infoRes = await http
        .get(
          Uri.https('www.googleapis.com', '/oauth2/v2/userinfo'),
          headers: {'Authorization': 'Bearer $accessToken'},
        )
        .timeout(const Duration(seconds: 15));
    var email = 'حساب Google';
    if (infoRes.statusCode == 200) {
      final info = jsonDecode(utf8.decode(infoRes.bodyBytes)) as Map<String, dynamic>;
      final rawEmail = '${info['email'] ?? ''}'.trim();
      if (rawEmail.isNotEmpty) email = rawEmail;
    }

    await prefs.setString(_prefWinAccessToken, accessToken);
    if (refreshToken.isNotEmpty) {
      await prefs.setString(_prefWinRefreshToken, refreshToken);
    }
    final expiryMs = DateTime.now().add(Duration(seconds: expiresIn - 60)).millisecondsSinceEpoch;
    await prefs.setInt(_prefWinExpiryMs, expiryMs);
    await prefs.setString(_prefWinEmail, email);
    return email;
  }

  static Future<Map<String, String>> _windowsAuthHeaders() async {
    final prefs = await SharedPreferences.getInstance();
    var accessToken = (prefs.getString(_prefWinAccessToken) ?? '').trim();
    final refreshToken = (prefs.getString(_prefWinRefreshToken) ?? '').trim();
    final expiryMs = prefs.getInt(_prefWinExpiryMs) ?? 0;
    final nowMs = DateTime.now().millisecondsSinceEpoch;

    if (accessToken.isEmpty || nowMs >= expiryMs) {
      if (refreshToken.isEmpty) {
        throw Exception('انتهت جلسة ويندوز — سجّل الدخول بحساب Google مرة أخرى.');
      }
      final clientId = (prefs.getString(_prefWinClientId) ?? '').trim();
      final clientSecret = (prefs.getString(_prefWinClientSecret) ?? '').trim();
      if (clientId.isEmpty) {
        throw Exception('معرّف Desktop OAuth Client ID مفقود.');
      }
      final body = <String, String>{
        'refresh_token': refreshToken,
        'client_id': clientId,
        'grant_type': 'refresh_token',
      };
      if (clientSecret.isNotEmpty) body['client_secret'] = clientSecret;
      final res = await http
          .post(Uri.https('oauth2.googleapis.com', '/token'), body: body)
          .timeout(const Duration(seconds: 20));
      if (res.statusCode != 200) {
        throw Exception('تعذّر تجديد جلسة Google على ويندوز — سجّل الدخول مرة أخرى.');
      }
      final tok = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
      accessToken = '${tok['access_token'] ?? ''}';
      final expiresIn = (tok['expires_in'] as num?)?.toInt() ?? 3600;
      await prefs.setString(_prefWinAccessToken, accessToken);
      await prefs.setInt(_prefWinExpiryMs, DateTime.now().add(Duration(seconds: expiresIn - 60)).millisecondsSinceEpoch);
    }
    return {'Authorization': 'Bearer $accessToken'};
  }

  static Future<void> signOut() async {
    if (isWindowsDesktop) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_prefWinAccessToken);
      await prefs.remove(_prefWinRefreshToken);
      await prefs.remove(_prefWinExpiryMs);
      await prefs.remove(_prefWinEmail);
      return;
    }
    await _signIn.signOut();
  }

  static Future<DateTime?> lastSyncAt() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_prefLastSync);
    if (raw == null || raw.isEmpty) return null;
    return DateTime.tryParse(raw);
  }

  static Future<void> _saveLastSyncNow() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefLastSync, DateTime.now().toIso8601String());
  }

  static Future<Map<String, String>> _authHeaders() async {
    if (isWindowsDesktop) {
      return _windowsAuthHeaders();
    }
    var account = _signIn.currentUser ?? await _signIn.signInSilently();
    account ??= await _signIn.signIn();
    if (account == null) {
      throw Exception('سجّل الدخول بحساب Google أولاً.');
    }
    Map<String, String> headers;
    try {
      headers = await account.authHeaders;
    } catch (e) {
      // في google_sign_in على أندرويد قد يظهر خطأ main thread deadlock مرة واحدة عقب الموافقة الأولى مباشرةً.
      if (e.toString().contains('main thread can lead to deadlock')) {
        await Future<void>.delayed(const Duration(milliseconds: 800));
        headers = await account.authHeaders;
      } else {
        rethrow;
      }
    }
    if (headers.isEmpty) {
      throw Exception('تعذّر الحصول على صلاحية الوصول إلى Google Drive.');
    }
    return headers;
  }

  static String _formatSize(int bytes) {
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / 1024).toStringAsFixed(0)} KB';
  }

  static Future<String?> _findBackupFileId(Map<String, String> headers) async {
    final uri = Uri.https('www.googleapis.com', '/drive/v3/files', {
      'spaces': 'appDataFolder',
      'fields': 'files(id,name,modifiedTime,size)',
      'q': "name='$_backupFileName' and trashed=false",
      'orderBy': 'modifiedTime desc',
      'pageSize': '5',
    });
    final res = await http.get(uri, headers: headers).timeout(const Duration(seconds: 20));
    if (res.statusCode != 200) {
      throw Exception('فشل البحث في Drive (HTTP ${res.statusCode}).');
    }
    final data = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
    final files = (data['files'] as List<dynamic>? ?? const <dynamic>[]);
    if (files.isEmpty) return null;
    final first = files.first as Map<String, dynamic>;
    return first['id'] as String?;
  }

  /// رفع كل المشروعات (ZIP بدون أسرار) إلى مجلد AppData المخفي في Google Drive.
  static Future<GoogleSyncResult> uploadBackup(ProjectsController projects) async {
    try {
      final headers = await _authHeaders();
      final bytes = await ProjectsBackup.exportAll(projects);
      if (bytes.isEmpty) {
        return const GoogleSyncResult(ok: false, message: 'تعذّر تجهيز ملف النسخة الاحتياطية.');
      }
      final existingId = await _findBackupFileId(headers);
      final meta = existingId == null
          ? jsonEncode({'name': _backupFileName, 'parents': ['appDataFolder']})
          : jsonEncode({'name': _backupFileName});

      const boundary = 'bf_drive_sync_boundary_24640';
      final bodyBuilder = BytesBuilder(copy: false);
      bodyBuilder.add(utf8.encode('--$boundary\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n$meta\r\n'));
      bodyBuilder.add(utf8.encode('--$boundary\r\nContent-Type: application/zip\r\n\r\n'));
      bodyBuilder.add(bytes);
      bodyBuilder.add(utf8.encode('\r\n--$boundary--\r\n'));

      final uri = existingId == null
          ? Uri.https('www.googleapis.com', '/upload/drive/v3/files', {'uploadType': 'multipart'})
          : Uri.https('www.googleapis.com', '/upload/drive/v3/files/$existingId', {'uploadType': 'multipart'});
      final reqHeaders = Map<String, String>.from(headers)
        ..['Content-Type'] = 'multipart/related; boundary=$boundary';

      final res = existingId == null
          ? await http.post(uri, headers: reqHeaders, body: bodyBuilder.toBytes()).timeout(const Duration(minutes: 2))
          : await http.patch(uri, headers: reqHeaders, body: bodyBuilder.toBytes()).timeout(const Duration(minutes: 2));

      if (res.statusCode < 200 || res.statusCode >= 300) {
        return GoogleSyncResult(ok: false, message: 'فشل الرفع إلى Drive (HTTP ${res.statusCode}).');
      }
      await _saveLastSyncNow();
      final sizeText = _formatSize(bytes.length);
      return GoogleSyncResult(ok: true, message: 'تم رفع نسخة سحابية بنجاح (${projects.items.length} مشروع • $sizeText).');
    } catch (e) {
      return GoogleSyncResult(ok: false, message: e.toString().replaceFirst('Exception: ', ''));
    }
  }

  /// استعادة المشروعات من Google Drive AppData (الأحدث يفوز، ولا تُمسح المشاريع الأحدث محلياً).
  static Future<GoogleSyncResult> downloadBackup(ProjectsController projects) async {
    try {
      final headers = await _authHeaders();
      final fileId = await _findBackupFileId(headers);
      if (fileId == null) {
        return const GoogleSyncResult(ok: false, message: 'لا توجد نسخة سحابية محفوظة على هذا الحساب بعد.');
      }
      final uri = Uri.https('www.googleapis.com', '/drive/v3/files/$fileId', {'alt': 'media'});
      final res = await http.get(uri, headers: headers).timeout(const Duration(minutes: 2));
      if (res.statusCode != 200) {
        return GoogleSyncResult(ok: false, message: 'فشل تنزيل النسخة من Drive (HTTP ${res.statusCode}).');
      }
      final result = await ProjectsBackup.importAll(projects, res.bodyBytes);
      if (result == null) {
        return const GoogleSyncResult(ok: false, message: 'الملف على Drive ليس نسخة احتياطية صالحة من المصنع.');
      }
      await _saveLastSyncNow();
      return GoogleSyncResult(
        ok: true,
        message: 'تمت المزامنة: إضافة ${result.added} • تحديث ${result.updated} • متخطّى ${result.skipped}.',
      );
    } catch (e) {
      return GoogleSyncResult(ok: false, message: e.toString().replaceFirst('Exception: ', ''));
    }
  }
}

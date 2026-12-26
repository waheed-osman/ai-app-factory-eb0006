import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:yaml/yaml.dart';

import '../models/project_file.dart';
import 'http_transport.dart';

/// بوابة التوافق قبل أي بناء: تصحح تلقائياً واجهات Flutter القديمة، وتتحقق من كل حزمة على pub.dev
/// (موجودة؟ إصدار متوافق مع Dart الحالي؟) فلا يكتشف المصنع المشكلة بعد فشل بناء كامل.
class Modernizer {
  Modernizer._();

  static final List<(RegExp, String)> _rules = [
    (RegExp(r'\.withOpacity\('), '.withValues(alpha: '),
    (RegExp(r'\bMaterialState'), 'WidgetState'),
    (RegExp(r'textTheme\.headline1\b'), 'textTheme.displayLarge'),
    (RegExp(r'textTheme\.headline2\b'), 'textTheme.displayMedium'),
    (RegExp(r'textTheme\.headline3\b'), 'textTheme.displaySmall'),
    (RegExp(r'textTheme\.headline4\b'), 'textTheme.headlineMedium'),
    (RegExp(r'textTheme\.headline5\b'), 'textTheme.headlineSmall'),
    (RegExp(r'textTheme\.headline6\b'), 'textTheme.titleLarge'),
    (RegExp(r'textTheme\.subtitle1\b'), 'textTheme.titleMedium'),
    (RegExp(r'textTheme\.subtitle2\b'), 'textTheme.titleSmall'),
    (RegExp(r'textTheme\.bodyText1\b'), 'textTheme.bodyLarge'),
    (RegExp(r'textTheme\.bodyText2\b'), 'textTheme.bodyMedium'),
    (RegExp(r'textTheme\.caption\b'), 'textTheme.bodySmall'),
    (RegExp(r'textTheme\.button\b'), 'textTheme.labelLarge'),
    (RegExp(r'textTheme\.overline\b'), 'textTheme.labelSmall'),
    (RegExp(r'\.onSurface\b'), '.onSurface'),
    (RegExp(r'colorScheme\.background\b'), 'colorScheme.surface'),
    // أسماء يخترعها النموذج وغير موجودة في Flutter
    (RegExp(r'MainAxisAlignment\.between\b'), 'MainAxisAlignment.spaceBetween'),
    (RegExp(r'MainAxisAlignment\.around\b'), 'MainAxisAlignment.spaceAround'),
    (RegExp(r'MainAxisAlignment\.evenly\b'), 'MainAxisAlignment.spaceEvenly'),
    (RegExp(r'FontWeight\.(?:semiBold|semibold|semi_bold)\b'), 'FontWeight.w600'),
    (RegExp(r'FontWeight\.medium\b'), 'FontWeight.w500'),
    (RegExp(r'FontWeight\.regular\b'), 'FontWeight.normal'),
    (RegExp(r'FontWeight\.extraBold\b'), 'FontWeight.w800'),
    (RegExp(r'FontWeight\.light\b'), 'FontWeight.w300'),
    (RegExp(r'const ErrorWidget\('), 'const Text('),
    // أسماء ثيمات تغيّرت في Flutter الحديث
    (RegExp(r'\bcardTheme:\s*(?:const\s+)?CardTheme\('), 'cardTheme: CardThemeData('),
    (RegExp(r'\bdialogTheme:\s*(?:const\s+)?DialogTheme\('), 'dialogTheme: DialogThemeData('),
    (RegExp(r'\btabBarTheme:\s*(?:const\s+)?TabBarTheme\('), 'tabBarTheme: TabBarThemeData('),
  ];

  static final RegExp _rawString = RegExp('\\br[\'"]');
  static final RegExp _backslashBeforeInterp = RegExp(r'''(?<=['"\s/+\-(:])\\\\(?=\$[A-Za-z_{])'''); // raw-safe: r'
  static final RegExp _looseDollar = RegExp(r'(?<![\w.\\])\$(?=[' "'" r'"\s\d])');

  /// علامة الدولار المفردة داخل نص Dart (كأن تكون وحدها بين علامتي اقتباس) تسبب خطأ «Expected an identifier»؛
  /// نهرّبها بشرطة مائلة، ونتجاهل الوصول إلى حقول السجلات (نقطة قبل الدولار) والأسطر التي فيها نص خام.
  static String _escapeLooseDollars(String text) {
    if (!text.contains(r'$')) return text;
    final lines = text.split('\n');
    for (var i = 0; i < lines.length; i++) {
      final l = lines[i];
      if (!l.contains(r'$') || _rawString.hasMatch(l)) continue;
      lines[i] = l.replaceAllMapped(_looseDollar, (m) => r'\$');
      // نص يبدأ بشرطتين مائلتين ثم متغيّر (مثل عملة) يطبع الشرطة بدل الدولار؛ نحوله إلى دولار مهرَّب.
      lines[i] = lines[i].replaceAllMapped(_backslashBeforeInterp, (m) => r'\$'); // raw-safe: r'
    }
    return lines.join('\n');
  }


  static final RegExp _runtimeOnLine = RegExp(
    r'\.(?:withValues|withOpacity)\(|\.shade\d+\b|\bColors\.\w+\[|\bDateTime\.now\(|\b(?:Theme|MediaQuery|ColorScheme|Localizations|DefaultTextStyle|IconTheme|Navigator|ScaffoldMessenger)\.of\(',
  );
  static final RegExp _leadingConst = RegExp(r'\bconst\s+(?=[A-Z_\[])');

  /// يزيل كلمة const من نفس السطر عندما يحتوي السطر بوضوح على تعبير وقت تشغيل غير ثابت
  /// (مثل .withValues أو Theme.of أو MediaQuery.of) لتفادي خطأ const_with_non_constant_argument.
  static String _stripInvalidConst(String text) {
    if (!text.contains('const ')) return text;
    final lines = text.split('\n');
    for (var i = 0; i < lines.length; i++) {
      final l = lines[i];
      if (!l.contains('const ') || !_runtimeOnLine.hasMatch(l)) continue;
      lines[i] = l.replaceAll(_leadingConst, '');
    }
    return lines.join('\n');
  }


  /// يصلح النصوص المفردة/المزدوجة التي كسرها النموذج بنزول سطر فعلي (Unterminated string literal)
  /// بتحويل النزول الفعلي إلى \n، بشرط وجود علامة الإغلاق المطابقة خلال 3 أسطر/400 حرف.
  /// يتجاهل النصوص الثلاثية (''' / \"\"\") والنصوص الخام (r'...') والتعليقات.
  static String _fixUnterminatedMultilineStrings(String text) {
    if (!text.contains('\n')) return text;
    final out = StringBuffer();
    final n = text.length;
    var i = 0;

    bool isIdent(int code) =>
        (code >= 48 && code <= 57) ||
        (code >= 65 && code <= 90) ||
        (code >= 97 && code <= 122) ||
        code == 95 ||
        code == 36;

    while (i < n) {
      final c = text[i];
      // تعليق سطر واحد
      if (c == '/' && i + 1 < n && text[i + 1] == '/') {
        final end = text.indexOf('\n', i);
        if (end == -1) {
          out.write(text.substring(i));
          break;
        }
        out.write(text.substring(i, end + 1));
        i = end + 1;
        continue;
      }
      // تعليق متعدد الأسطر
      if (c == '/' && i + 1 < n && text[i + 1] == '*') {
        final end = text.indexOf('*/', i + 2);
        if (end == -1) {
          out.write(text.substring(i));
          break;
        }
        out.write(text.substring(i, end + 2));
        i = end + 2;
        continue;
      }
      // نصوص ثلاثية
      if ((c == "'" || c == '"') && i + 2 < n && text[i + 1] == c && text[i + 2] == c) {
        final tri = '$c$c$c';
        final isRaw = i > 0 && text[i - 1] == 'r' && (i == 1 || !isIdent(text.codeUnitAt(i - 2)));
        out.write(tri);
        i += 3;
        while (i < n) {
          if (!isRaw && text[i] == '\\' && i + 1 < n) {
            out.write(text.substring(i, i + 2));
            i += 2;
            continue;
          }
          if (i + 2 < n && text[i] == c && text[i + 1] == c && text[i + 2] == c) {
            out.write(tri);
            i += 3;
            break;
          }
          out.write(text[i]);
          i++;
        }
        continue;
      }
      // نص مفرد أو مزدوج
      if (c == "'" || c == '"') {
        final q = c;
        final isRaw = i > 0 && text[i - 1] == 'r' && (i == 1 || !isIdent(text.codeUnitAt(i - 2)));
        if (isRaw) {
          out.write(q);
          i++;
          while (i < n) {
            out.write(text[i]);
            if (text[i] == q) {
              i++;
              break;
            }
            if (text[i] == '\n') {
              i++;
              break;
            }
            i++;
          }
          continue;
        }
        // امسح النص بحثاً عن علامة الإغلاق. لا نقيد الطول على نفس السطر أبداً؛
        // نطبق حد 3 أسطر/400 حرف بعد أول نزول سطر فعلي فقط حتى لا نفقد التزامن مع السلاسل الطويلة السليمة.
        var j = i + 1;
        var hasNewline = false;
        var newlines = 0;
        var afterNewlineChars = 0;
        var closedAt = -1;
        while (j < n && newlines <= 3 && afterNewlineChars <= 400) {
          final ch = text[j];
          if (ch == '\\' && j + 1 < n) {
            j += 2;
            if (hasNewline) afterNewlineChars += 2;
            continue;
          }
          if (ch == '\n') {
            hasNewline = true;
            newlines++;
            j++;
            continue;
          }
          if (ch == q) {
            closedAt = j;
            break;
          }
          j++;
          if (hasNewline) afterNewlineChars++;
        }
        if (closedAt != -1) {
          final body = text.substring(i + 1, closedAt);
          out.write(q);
          if (hasNewline) {
            out.write(body.replaceAll('\r\n', r'\n').replaceAll('\n', r'\n'));
          } else {
            out.write(body);
          }
          out.write(q);
          i = closedAt + 1;
          continue;
        }
        out.write(q);
        i++;
        continue;
      }
      out.write(c);
      i++;
    }
    return out.toString();
  }

  /// يرجع الملفات بعد التحديث وقائمة بما غُيّر.
  static (List<ProjectFile>, List<String>) apply(List<ProjectFile> files) {
    final changes = <String>[];
    final out = <ProjectFile>[];
    for (final f in files) {
      if (!f.path.startsWith('lib/') || !f.path.endsWith('.dart')) {
        out.add(f);
        continue;
      }
      var t = f.text;
      final before = t;
      for (final r in _rules) {
        t = t.replaceAll(r.$1, r.$2); // raw-safe: r'
      }
      t = _escapeLooseDollars(t);
      t = _stripInvalidConst(t);
      t = _fixUnterminatedMultilineStrings(t);
      if (t != before) {
        changes.add(f.path);
        out.add(ProjectFile.text(f.path, t));
      } else {
        out.add(f);
      }
    }
    final mocked = _mockPluginsInTests(out, changes);
    final fixed = _fixSelfPackageImports(mocked, changes);
    final synced = _syncApplicationIdFromAppIdTxt(fixed, changes);
    final withAssets = _registerExistingAssetsInPubspec(synced, changes);
    return (withAssets, changes);
  }


  /// هل يعتمد المشروع على google_sign_in دون وجود مسار OAuth 2.0 Loopback لويندوز؟
  static bool needsWindowsGoogleOAuth(List<ProjectFile> files) {
    final pub = files.where((f) => f.path == 'pubspec.yaml');
    if (pub.isEmpty) return false;
    final pubText = pub.first.text;
    if (!RegExp(r'^\s*google_sign_in\s*:', multiLine: true).hasMatch(pubText)) return false;
    for (final f in files) {
      if (!f.path.startsWith('lib/') || !f.path.endsWith('.dart')) continue;
      final t = f.text;
      if (t.contains('oauth2callback') || t.contains('loopbackIPv4')) return false;
    }
    return true;
  }

  /// يضيف ملف lib/services/win_google_oauth.dart المساعد الجاهز تلقائياً عند بناء ويندوز
  /// (فقط إذا كانت url_launcher وhttp وshared_preferences متوفرة في pubspec.yaml ولم يكن الملف موجوداً).
  static (List<ProjectFile>, bool) ensureWindowsGoogleOAuthHelper(List<ProjectFile> files) {
    if (!needsWindowsGoogleOAuth(files)) return (files, false);
    final pub = files.firstWhere((f) => f.path == 'pubspec.yaml').text;
    final hasDeps = RegExp(r'^\s*url_launcher\s*:', multiLine: true).hasMatch(pub) &&
        RegExp(r'^\s*http\s*:', multiLine: true).hasMatch(pub) &&
        RegExp(r'^\s*shared_preferences\s*:', multiLine: true).hasMatch(pub);
    if (!hasDeps) return (files, false);
    if (files.any((f) => f.path == 'lib/services/win_google_oauth.dart')) return (files, false);
    final out = List<ProjectFile>.from(files)
      ..add(ProjectFile.text('lib/services/win_google_oauth.dart', _winGoogleOAuthTemplate));
    return (out, true);
  }

  /// يربط WinGoogleOAuth تلقائياً داخل GoogleDriveSync وGoogleDriveSyncCard عند بناء ويندوز (بدون لمس كود الأندرويد).
  /// يعمل بأمان فقط عندما تتطابق البنية المعروفة؛ وإلا يترك الملف كما هو.
  static (List<ProjectFile>, List<String>) wireWindowsGoogleOAuth(List<ProjectFile> files) {
    final wired = <String>[];
    final pub = files.where((f) => f.path == 'pubspec.yaml');
    if (pub.isEmpty) return (files, wired);
    final nameMatch = RegExp(r'^name:\s*([A-Za-z0-9_]+)', multiLine: true).firstMatch(pub.first.text);
    final pkgName = nameMatch?.group(1);
    if (pkgName == null || pkgName.isEmpty) return (files, wired);
    if (!files.any((f) => f.path == 'lib/services/win_google_oauth.dart')) return (files, wired);

    final out = List<ProjectFile>.from(files);
    final winImport = "import 'package:$pkgName/services/win_google_oauth.dart';";
    var hasSyncBridge = out.any((f) =>
        f.path.startsWith('lib/') &&
        f.path.endsWith('.dart') &&
        f.text.contains('class GoogleDriveSync') &&
        f.text.contains('hasWindowsOAuthConfig'));

    for (var i = 0; i < out.length; i++) {
      final f = out[i];
      if (!f.path.startsWith('lib/') || !f.path.endsWith('.dart')) continue;
      if (f.path == 'lib/services/win_google_oauth.dart') continue;
      var txt = f.text;
      if (txt.contains('WinGoogleOAuth')) {
        if (txt.contains('class GoogleDriveSync') && txt.contains('hasWindowsOAuthConfig')) {
          hasSyncBridge = true;
        }
        continue;
      }

      // 1) ربط آمن داخل كلاس GoogleDriveSync القياسي فقط
      if (txt.contains('class GoogleDriveSync') &&
          txt.contains('Future<Map<String, String>> _authHeaders() async {') &&
          txt.contains('Future<void> signOut() async {')) {
        var changed = false;
        if (!txt.contains(winImport)) {
          txt = '$winImport\n$txt';
          changed = true;
        }
        // توجيه _authHeaders إلى WinGoogleOAuth على ويندوز
        const authSig = 'Future<Map<String, String>> _authHeaders() async {';
        if (txt.contains(authSig)) {
          txt = txt.replaceFirst(
            authSig,
            '$authSig\n    if (WinGoogleOAuth.isWindowsDesktop) return WinGoogleOAuth.authHeaders();',
          );
          changed = true;
        }
        // توجيه signOut إلى WinGoogleOAuth على ويندوز
        const outSig = 'Future<void> signOut() async {';
        if (txt.contains(outSig)) {
          txt = txt.replaceFirst(
            outSig,
            '$outSig\n    if (WinGoogleOAuth.isWindowsDesktop) { await WinGoogleOAuth.signOut(); return; }',
          );
          changed = true;
        }
        // دوال مساعدة جاهزة لبطاقة المزامنة عند توفر التوقيعات المعروفة
        if (!txt.contains('hasWindowsOAuthConfig')) {
          final classEnd = txt.lastIndexOf('}');
          if (classEnd > 0) {
            final buf = StringBuffer()
              ..writeln('  static bool get isWindowsDesktop => WinGoogleOAuth.isWindowsDesktop;')
              ..writeln('  Future<bool> hasWindowsOAuthConfig() => WinGoogleOAuth.isConfigured();')
              ..writeln("  Future<void> saveWindowsOAuthConfig({required String clientId, String clientSecret = ''}) =>")
              ..writeln('      WinGoogleOAuth.saveConfig(clientId: clientId, clientSecret: clientSecret);');
            if (txt.contains('_signIn')) {
              buf
                ..writeln('  Future<String?> currentEmail() async =>')
                ..writeln('      WinGoogleOAuth.isWindowsDesktop ? WinGoogleOAuth.currentEmail() : _signIn.currentUser?.email;');
            }
            if (txt.contains('trySilentSignIn()')) {
              buf
                ..writeln('  Future<String?> trySilentSignInEmail() async {')
                ..writeln('    if (WinGoogleOAuth.isWindowsDesktop) return WinGoogleOAuth.currentEmail();')
                ..writeln('    final acc = await trySilentSignIn();')
                ..writeln('    return acc?.email;')
                ..writeln('  }');
            }
            if (txt.contains('signIn()')) {
              buf
                ..writeln('  Future<String?> signInEmail() async {')
                ..writeln('    if (WinGoogleOAuth.isWindowsDesktop) return WinGoogleOAuth.signIn();')
                ..writeln('    final acc = await signIn();')
                ..writeln('    return acc?.email;')
                ..writeln('  }');
            }
            txt = '${txt.substring(0, classEnd)}${buf.toString()}}\n';
            changed = true;
            hasSyncBridge = true;
          }
        }
        if (changed) {
          out[i] = ProjectFile.text(f.path, txt);
          wired.add(f.path);
        }
      }
    }

    // 2) ربط آمن داخل بطاقة GoogleDriveSyncCard القياسية عند توفر الجسر داخل GoogleDriveSync
    if (hasSyncBridge) {
      for (var i = 0; i < out.length; i++) {
        final f = out[i];
        if (!f.path.startsWith('lib/') || !f.path.endsWith('.dart')) continue;
        var txt = f.text;
        if (txt.contains('_promptWindowsOAuthConfig')) continue;
        if (!txt.contains('class GoogleDriveSyncCard') ||
            !txt.contains('class _GoogleDriveSyncCardState') ||
            !txt.contains('final GoogleDriveSync _sync = GoogleDriveSync.i;') ||
            !txt.contains('await _sync.trySilentSignIn();') ||
            !txt.contains('final acc = await _sync.signIn();')) {
          continue;
        }
        var changed = false;

        // إضافة متغير حالة _email لعرض بريد ويندوز بدون الاعتماد على _sync.currentUser
        if (!txt.contains('String? _email;') && txt.contains('DateTime? _lastSync;')) {
          txt = txt.replaceFirst(
            'DateTime? _lastSync;',
            'DateTime? _lastSync;\n  String? _email;',
          );
          changed = true;
        }

        // تحديث _init لقراءة البريد عبر trySilentSignInEmail
        const oldInit = '''  Future<void> _init() async {
    await _sync.trySilentSignIn();
    final last = await _sync.getLastSync();
    if (!mounted) return;
    setState(() => _lastSync = last);
  }''';
        const newInit = '''  Future<void> _init() async {
    final email = await _sync.trySilentSignInEmail();
    final last = await _sync.getLastSync();
    if (!mounted) return;
    setState(() {
      _email = email;
      _lastSync = last;
    });
  }''';
        if (txt.contains(oldInit)) {
          txt = txt.replaceFirst(oldInit, newInit);
          changed = true;
        }

        // تحديث _doSignIn لطلب Client ID على ويندوز عند الحاجة ثم استدعاء signInEmail
        const oldSignIn = r'''  Future<void> _doSignIn() => _run(() async {
        final acc = await _sync.signIn();
        if (!mounted) return;
        if (acc != null) {
          toast(context, 'تم تسجيل الدخول: ${acc.email}');
        }
      });''';
        const newSignIn = r'''  Future<bool> _promptWindowsOAuthConfig() async {
    final idCtrl = TextEditingController();
    final secCtrl = TextEditingController();
    try {
      final saved = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('إعداد دخول Google على ويندوز'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'أدخل Desktop OAuth Client ID من Google Cloud (يُحفظ محلياً على هذا الجهاز فقط):',
                  style: TextStyle(fontSize: 13),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: idCtrl,
                  textDirection: TextDirection.ltr,
                  decoration: const InputDecoration(
                    labelText: 'Desktop Client ID',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: secCtrl,
                  textDirection: TextDirection.ltr,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Client Secret (اختياري / موصى به)',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () {
                if (idCtrl.text.trim().isEmpty) return;
                Navigator.pop(ctx, true);
              },
              child: const Text('حفظ والمتابعة'),
            ),
          ],
        ),
      );
      if (saved != true) return false;
      final cid = idCtrl.text.trim();
      if (cid.isEmpty) return false;
      await _sync.saveWindowsOAuthConfig(
        clientId: cid,
        clientSecret: secCtrl.text.trim(),
      );
      return true;
    } finally {
      idCtrl.dispose();
      secCtrl.dispose();
    }
  }

  Future<void> _doSignIn() => _run(() async {
        if (GoogleDriveSync.isWindowsDesktop && !await _sync.hasWindowsOAuthConfig()) {
          final ok = await _promptWindowsOAuthConfig();
          if (!ok) return;
        }
        final email = await _sync.signInEmail();
        if (!mounted) return;
        if (email != null) {
          setState(() => _email = email);
          toast(context, 'تم تسجيل الدخول: $email');
        }
      });''';
        if (txt.contains(oldSignIn)) {
          txt = txt.replaceFirst(oldSignIn, newSignIn);
          changed = true;
        }

        // تحديث _doSignOut لمسح _email من الواجهة
        const oldSignOut = '''  Future<void> _doSignOut() => _run(() async {
        await _sync.signOut();
        if (!mounted) return;
        toast(context, 'تم تسجيل الخروج من Google Drive');
      });''';
        const newSignOut = '''  Future<void> _doSignOut() => _run(() async {
        await _sync.signOut();
        if (!mounted) return;
        setState(() => _email = null);
        toast(context, 'تم تسجيل الخروج من Google Drive');
      });''';
        if (txt.contains(oldSignOut)) {
          txt = txt.replaceFirst(oldSignOut, newSignOut);
          changed = true;
        }

        // تحديث build() ليعتمد على _email ?? _sync.currentUser?.email
        if (txt.contains('final user = _sync.currentUser;')) {
          txt = txt.replaceFirst(
            'final user = _sync.currentUser;',
            'final email = _email ?? _sync.currentUser?.email;',
          );
          txt = txt.replaceAll('if (user != null)', 'if (email != null)');
          txt = txt.replaceAll('if (user == null)', 'if (email == null)');
          txt = txt.replaceAll('user.email,', 'email,');
          changed = true;
        }

        if (changed) {
          out[i] = ProjectFile.text(f.path, txt);
          wired.add(f.path);
        }
      }
    }

    return (out, wired);
  }

  static const String _winGoogleOAuthTemplate = '''import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

/// مساعد تلقائي من مصنع التطبيقات لدعم تسجيل الدخول بـ Google على ويندوز (OAuth 2.0 Loopback).
/// لا يحوي أي أسرار مدمجة: يحفظ Desktop Client ID/Secret محلياً على جهاز المستخدم فقط.
class WinGoogleOAuth {
  WinGoogleOAuth._();

  static const String _kCid = 'wf_win_oauth_cid';
  static const String _kCs = 'wf_win_oauth_cs';
  static const String _kAt = 'wf_win_oauth_at';
  static const String _kRt = 'wf_win_oauth_rt';
  static const String _kExp = 'wf_win_oauth_exp';
  static const String _kMail = 'wf_win_oauth_mail';

  static bool get isWindowsDesktop => !kIsWeb && Platform.isWindows;

  static Future<bool> isConfigured() async {
    final p = await SharedPreferences.getInstance();
    return (p.getString(_kCid) ?? '').trim().isNotEmpty;
  }

  static Future<void> saveConfig({required String clientId, String clientSecret = ''}) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_kCid, clientId.trim());
    await p.setString(_kCs, clientSecret.trim());
  }

  static Future<String?> currentEmail() async {
    final p = await SharedPreferences.getInstance();
    final mail = p.getString(_kMail);
    final rt = p.getString(_kRt);
    final at = p.getString(_kAt);
    if ((mail ?? '').isNotEmpty && ((rt ?? '').isNotEmpty || (at ?? '').isNotEmpty)) return mail;
    return null;
  }

  static Future<String> signIn({
    List<String> scopes = const <String>['email', 'profile', 'https://www.googleapis.com/auth/drive.appdata'],
  }) async {
    final p = await SharedPreferences.getInstance();
    final cid = (p.getString(_kCid) ?? '').trim();
    final cs = (p.getString(_kCs) ?? '').trim();
    if (cid.isEmpty) {
      throw StateError('أدخل Desktop OAuth Client ID أولاً.');
    }
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final redirectUri = 'http://127.0.0.1:\${server.port}/oauth2callback';
    final rnd = Random.secure();
    final state = List<int>.generate(16, (_) => rnd.nextInt(256))
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
    final authUri = Uri.https('accounts.google.com', '/o/oauth2/v2/auth', {
      'client_id': cid,
      'redirect_uri': redirectUri,
      'response_type': 'code',
      'scope': scopes.join(' '),
      'access_type': 'offline',
      'prompt': 'consent',
      'state': state,
    });
    try {
      final ok = await launchUrl(authUri, mode: LaunchMode.externalApplication);
      if (!ok) throw StateError('browser');
    } catch (_) {
      await server.close(force: true);
      throw StateError('تعذّر فتح المتصفح لإتمام تسجيل الدخول.');
    }
    String? code;
    String? err;
    try {
      await for (final req in server.timeout(const Duration(minutes: 3))) {
        if (req.uri.path == '/oauth2callback') {
          code = req.uri.queryParameters['code'];
          err = req.uri.queryParameters['error'];
          if (req.uri.queryParameters['state'] != state) {
            code = null;
            err ??= 'state_mismatch';
          }
          req.response.statusCode = 200;
          req.response.headers.contentType = ContentType.html;
          req.response.write(err != null
              ? '<!doctype html><html dir="rtl" lang="ar"><meta charset="utf-8"><body style="text-align:center;padding:40px"><h2>تم إلغاء تسجيل الدخول</h2></body></html>'
              : '<!doctype html><html dir="rtl" lang="ar"><meta charset="utf-8"><body style="text-align:center;padding:40px"><h2>تم تسجيل الدخول بنجاح</h2><p>يمكنك العودة للتطبيق.</p></body></html>');
          await req.response.close();
          break;
        }
        req.response.statusCode = 404;
        await req.response.close();
      }
    } finally {
      await server.close(force: true);
    }
    if (err != null || code == null || code.isEmpty) {
      throw StateError('لم يكتمل تسجيل الدخول عبر المتصفح.');
    }
    final body = <String, String>{
      'code': code,
      'client_id': cid,
      'redirect_uri': redirectUri,
      'grant_type': 'authorization_code',
      if (cs.isNotEmpty) 'client_secret': cs,
    };
    final res = await http.post(Uri.https('oauth2.googleapis.com', '/token'), body: body);
    if (res.statusCode != 200) throw StateError('فشل تبادل الرمز مع Google (\${res.statusCode}).');
    final tok = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
    final at = '\${tok['access_token'] ?? ''}';
    final rt = '\${tok['refresh_token'] ?? ''}';
    final exp = (tok['expires_in'] as num?)?.toInt() ?? 3600;
    final info = await http.get(
      Uri.https('www.googleapis.com', '/oauth2/v2/userinfo'),
      headers: {'Authorization': 'Bearer \$at'},
    );
    var email = 'حساب Google';
    if (info.statusCode == 200) {
      final m = jsonDecode(utf8.decode(info.bodyBytes)) as Map<String, dynamic>;
      final raw = '\${m['email'] ?? ''}'.trim();
      if (raw.isNotEmpty) email = raw;
    }
    await p.setString(_kAt, at);
    if (rt.isNotEmpty) await p.setString(_kRt, rt);
    await p.setInt(_kExp, DateTime.now().add(Duration(seconds: exp - 60)).millisecondsSinceEpoch);
    await p.setString(_kMail, email);
    return email;
  }

  static Future<Map<String, String>> authHeaders() async {
    final p = await SharedPreferences.getInstance();
    var at = (p.getString(_kAt) ?? '').trim();
    final rt = (p.getString(_kRt) ?? '').trim();
    final exp = p.getInt(_kExp) ?? 0;
    if (at.isEmpty || DateTime.now().millisecondsSinceEpoch >= exp) {
      if (rt.isEmpty) throw StateError('انتهت جلسة ويندوز — سجّل الدخول مجدداً.');
      final cid = (p.getString(_kCid) ?? '').trim();
      final cs = (p.getString(_kCs) ?? '').trim();
      final body = <String, String>{
        'refresh_token': rt,
        'client_id': cid,
        'grant_type': 'refresh_token',
        if (cs.isNotEmpty) 'client_secret': cs,
      };
      final res = await http.post(Uri.https('oauth2.googleapis.com', '/token'), body: body);
      if (res.statusCode != 200) throw StateError('تعذّر تجديد الجلسة على ويندوز.');
      final tok = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
      at = '\${tok['access_token'] ?? ''}';
      final expIn = (tok['expires_in'] as num?)?.toInt() ?? 3600;
      await p.setString(_kAt, at);
      await p.setInt(_kExp, DateTime.now().add(Duration(seconds: expIn - 60)).millisecondsSinceEpoch);
    }
    return <String, String>{'Authorization': 'Bearer \$at'};
  }

  static Future<void> signOut() async {
    final p = await SharedPreferences.getInstance();
    await p.remove(_kAt);
    await p.remove(_kRt);
    await p.remove(_kExp);
    await p.remove(_kMail);
  }
}
''';


  static const Set<String> _assetExts = {
    '.png', '.jpg', '.jpeg', '.webp', '.gif', '.svg', '.json', '.ttf', '.otf',
  };

  /// يقرأ أبعاد PNG (العرض، الارتفاع) من رأس IHDR فقط دون مكتبات خارجية.
  static (int, int)? readPngDimensions(List<int> bytes) {
    if (bytes.length < 24) return null;
    const sig = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
    for (var i = 0; i < 8; i++) {
      if (bytes[i] != sig[i]) return null;
    }
    final w = ((bytes[16] & 0xFF) << 24) |
        ((bytes[17] & 0xFF) << 16) |
        ((bytes[18] & 0xFF) << 8) |
        (bytes[19] & 0xFF);
    final h = ((bytes[20] & 0xFF) << 24) |
        ((bytes[21] & 0xFF) << 16) |
        ((bytes[22] & 0xFF) << 8) |
        (bytes[23] & 0xFF);
    if (w <= 0 || h <= 0) return null;
    return (w, h);
  }

  /// يُرجع تحذيرات فقط لأيقونات PNG صغيرة (< 512) أو غير مربعة دون تعديل أي ملف.
  static List<String> checkIconDimensions(List<ProjectFile> files) {
    final warnings = <String>[];
    for (final f in files) {
      final norm = f.path.replaceAll('\\', '/').toLowerCase();
      if (!(norm == 'assets/icon.png' || norm == 'assets/icon/app_icon.png' || norm == 'icon.png')) {
        continue;
      }
      final dims = readPngDimensions(f.bytes);
      if (dims == null) continue;
      final (w, h) = dims;
      if (w < 512 || h < 512) {
        warnings.add('الأيقونة ${f.path} أبعادها صغيرة (${w}x$h) — يُفضَّل 512x512 أو 1024x1024.');
      } else if (w != h) {
        warnings.add('الأيقونة ${f.path} غير مربعة (${w}x$h) — قد تُقص على أندرويد أو Google Play.');
      }
    }
    return warnings;
  }

  /// يسجّل ملفات الأصول الموجودة فعلياً داخل assets/ في pubspec.yaml فقط إذا كانت غير مُسجَّلة.
  static List<ProjectFile> _registerExistingAssetsInPubspec(
    List<ProjectFile> files,
    List<String> changes,
  ) {
    final pubIdx = files.indexWhere((f) => f.path == 'pubspec.yaml');
    if (pubIdx < 0) return files;
    final foundPaths = <String>[];
    for (final f in files) {
      final norm = f.path.replaceAll('\\', '/');
      if (!norm.startsWith('assets/')) continue;
      final dot = norm.lastIndexOf('.');
      if (dot < 0 || !_assetExts.contains(norm.substring(dot).toLowerCase())) continue;
      foundPaths.add(norm);
    }
    if (foundPaths.isEmpty) return files;

    final pub = files[pubIdx].text;
    final flutterRe = RegExp(r'^flutter:\s*$', multiLine: true);
    if (!flutterRe.hasMatch(pub)) return files;

    final declared = <String>{};
    final lines = pub.split('\n');
    var inFlutter = false;
    var inAssets = false;
    var assetsLineIdx = -1;
    var flutterLineIdx = -1;
    for (var i = 0; i < lines.length; i++) {
      final l = lines[i];
      if (RegExp(r'^flutter:\s*$').hasMatch(l)) {
        inFlutter = true;
        flutterLineIdx = i;
        inAssets = false;
        continue;
      }
      if (inFlutter && l.isNotEmpty && !l.startsWith(' ') && !l.startsWith('\t')) {
        inFlutter = false;
        inAssets = false;
      }
      if (inFlutter && RegExp(r'^  assets:\s*$').hasMatch(l)) {
        inAssets = true;
        assetsLineIdx = i;
        continue;
      }
      if (inAssets) {
        final m = RegExp(r'''^\s+-\s+['"]?([^'"#\r]+)['"]?''').firstMatch(l);
        if (m != null) {
          declared.add(m.group(1)!.trim().replaceAll('\\', '/'));
        } else if (l.trim().isNotEmpty && !l.startsWith('    ')) {
          inAssets = false;
        }
      }
    }

    bool isCovered(String path) {
      for (final d in declared) {
        if (d == path) return true;
        if (d.endsWith('/') && path.startsWith(d)) return true;
      }
      return false;
    }

    final missing = foundPaths.where((p) => !isCovered(p)).toList()..sort();
    if (missing.isEmpty) return files;

    // لو assets مكتوبة بصيغة سطر واحد (assets: [..]) أو مفتاح assets موجود بشكل آخر: لا نضيف مفتاحاً مكرراً.
    if (assetsLineIdx < 0 && RegExp(r'^  assets:', multiLine: true).hasMatch(pub)) return files;
    final updated = List<String>.from(lines);
    if (assetsLineIdx >= 0) {
      final entries = missing.map((p) => '    - $p').toList();
      updated.insertAll(assetsLineIdx + 1, entries);
    } else if (flutterLineIdx >= 0) {
      final entries = ['  assets:', ...missing.map((p) => '    - $p')];
      updated.insertAll(flutterLineIdx + 1, entries);
    }
    final out = List<ProjectFile>.from(files);
    out[pubIdx] = ProjectFile.text('pubspec.yaml', updated.join('\n'));
    changes.add('pubspec.yaml (تسجيل أصول موجودة: ${missing.length})');
    return out;
  }

  static final RegExp _appIdRe = RegExp(r'^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)+$');
  static final RegExp _gradleAppIdRe = RegExp(r'(applicationId(?:\s*=)?\s*)"[^"]*"');

  /// يزامن applicationId داخل android/app/build.gradle(.kts) تلقائياً مع tool/app_id.txt
  /// ويمنع استبدال معرّف حقيقي بـ com.example. قبل الإرسال لأي معمل بناء (كمبيوتر أو سحابي).
  static List<ProjectFile> _syncApplicationIdFromAppIdTxt(List<ProjectFile> files, List<String> changes) {
    String? desired;
    for (final f in files) {
      if (f.path == 'tool/app_id.txt') {
        final v = f.text.trim();
        if (v.isNotEmpty) desired = v;
        break;
      }
    }
    if (desired == null || !_appIdRe.hasMatch(desired)) return files;
    if (desired == 'com.example' || desired.startsWith('com.example.')) return files;

    final out = <ProjectFile>[];
    var patched = false;
    for (final f in files) {
      if (!patched && (f.path == 'android/app/build.gradle.kts' || f.path == 'android/app/build.gradle')) {
        final m = _gradleAppIdRe.firstMatch(f.text);
        if (m != null) {
          final updated = f.text.replaceFirst(_gradleAppIdRe, '${m.group(1)}"$desired"');
          if (updated != f.text) {
            out.add(ProjectFile.text(f.path, updated));
            changes.add('${f.path} (applicationId=$desired)');
          } else {
            out.add(f);
          }
          patched = true;
          continue;
        }
      }
      out.add(f);
    }
    return out;
  }


  static final RegExp _pkgImportRe = RegExp(
    r'''((?:import|export|part)\s+['"]package:)([a-zA-Z0-9_]+)(/[^'"]+['"])''',
  );

  /// يصحّح تلقائياً أي استيراد بحزمة محلية مكتوبة خطأ (مثل rozmana_plus بدل roznama_plus)
  /// طالما اسم الحزمة غير مُعلن في pubspec.yaml والملف الهدف موجود فعلياً داخل lib/.
  static List<ProjectFile> _fixSelfPackageImports(List<ProjectFile> files, List<String> changes) {
    final pub = files.where((f) => f.path == 'pubspec.yaml');
    if (pub.isEmpty) return files;
    String? appName;
    final declared = <String>{'flutter', 'flutter_test', 'flutter_localizations'};
    try {
      final doc = loadYaml(pub.first.text);
      if (doc is YamlMap) {
        appName = doc['name']?.toString().trim();
        for (final sec in const ['dependencies', 'dev_dependencies']) {
          final m = doc[sec];
          if (m is YamlMap) {
            for (final k in m.keys) {
              declared.add(k.toString());
            }
          }
        }
      }
    } catch (_) {
      return files;
    }
    if (appName == null || appName.isEmpty) return files;
    final byPath = {for (final f in files) f.path};
    final out = <ProjectFile>[];
    for (final f in files) {
      if (!f.path.endsWith('.dart')) {
        out.add(f);
        continue;
      }
      var changed = false;
      final fixed = f.text.replaceAllMapped(_pkgImportRe, (m) {
        final pkg = m.group(2)!;
        final tail = m.group(3)!; // "/models/foo.dart'"
        final inner = tail.substring(1, tail.length - 1);
        if (pkg != appName && !declared.contains(pkg) && byPath.contains('lib/$inner')) {
          changed = true;
          return '${m.group(1)}$appName$tail';
        }
        return m.group(0)!;
      });
      if (changed) {
        if (!changes.contains(f.path)) changes.add(f.path);
        out.add(ProjectFile.text(f.path, fixed));
      } else {
        out.add(f);
      }
    }
    return out;
  }

  static final RegExp _mainDecl = RegExp(r'^void main\(\)\s*(?:async\s*)?\{', multiLine: true);

  /// اختبارات تلمس مزوّداً أو خدمة تستخدم shared_preferences تفشل بـ MissingPluginException؛
  /// نضيف تهيئة الاختبار وقيماً وهمية في بداية main() تلقائياً.
  static List<ProjectFile> _mockPluginsInTests(List<ProjectFile> files, List<String> changes) {
    final pubspec = files.where((f) => f.path == 'pubspec.yaml');
    if (pubspec.isEmpty || !pubspec.first.text.contains('shared_preferences')) return files;
    final out = <ProjectFile>[];
    for (final f in files) {
      if (!f.path.startsWith('test/') || !f.path.endsWith('.dart')) {
        out.add(f);
        continue;
      }
      final t = f.text;
      final touchesApp = RegExp(r'''import\s+['"]package:[^'"]+/(?:providers|services|repositories|controllers)/''').hasMatch(t) ||
          t.contains('pumpWidget(');
      if (!touchesApp || !t.contains('flutter_test') || t.contains('setMockInitialValues') || !_mainDecl.hasMatch(t)) {
        out.add(f);
        continue;
      }
      var nt = t.replaceFirstMapped(
        _mainDecl,
        (m) => '${m.group(0)}\n  TestWidgetsFlutterBinding.ensureInitialized();\n  SharedPreferences.setMockInitialValues(<String, Object>{});',
      );
      if (!nt.contains("package:shared_preferences/shared_preferences.dart")) {
        nt = "import 'package:shared_preferences/shared_preferences.dart';\n$nt";
      }
      changes.add(f.path);
      out.add(ProjectFile.text(f.path, nt));
    }
    return out;
  }
}

class DepReport {
  const DepReport({required this.files, this.changes = const [], this.unknown = const [], this.checked = 0});

  final List<ProjectFile> files;

  /// تعديلات الإصدارات (مثل: provider ^5.0.0 ← ^6.1.5).
  final List<String> changes;

  /// حزم غير موجودة على pub.dev (أسماء مخترعة).
  final List<String> unknown;
  final int checked;
}

class _Ver implements Comparable<_Ver> {
  _Ver(this.a, this.b, this.c);

  final int a, b, c;

  static _Ver? parse(String s) {
    final m = RegExp(r'(\d+)\.(\d+)\.(\d+)').firstMatch(s);
    if (m == null) return null;
    return _Ver(int.parse(m.group(1)!), int.parse(m.group(2)!), int.parse(m.group(3)!));
  }

  @override
  int compareTo(_Ver o) => a != o.a ? a.compareTo(o.a) : (b != o.b ? b.compareTo(o.b) : c.compareTo(o.c));

  bool operator <(_Ver o) => compareTo(o) < 0;
  bool operator >=(_Ver o) => compareTo(o) >= 0;

  @override
  String toString() => '$a.$b.$c';
}

class _Range {
  _Range(this.lo, this.hi);

  final _Ver? lo;
  final _Ver? hi; // حصري

  bool contains(_Ver v) => (lo == null || v >= lo!) && (hi == null || v < hi!);

  /// هل يوجد إصدار واحد على الأقل يحقق القيدين معاً؟
  bool intersects(_Range o) {
    final l = lo == null ? o.lo : (o.lo == null ? lo : (lo!.compareTo(o.lo!) >= 0 ? lo : o.lo));
    final h = hi == null ? o.hi : (o.hi == null ? hi : (hi!.compareTo(o.hi!) <= 0 ? hi : o.hi));
    return l == null || h == null || l < h;
  }

  static _Range? parse(String raw) {
    final s = raw.trim().replaceAll('"', '').replaceAll("'", '');
    if (s.isEmpty || s == 'any') return _Range(null, null);
    if (s.startsWith('^')) {
      final v = _Ver.parse(s);
      if (v == null) return null;
      final hi = v.a > 0 ? _Ver(v.a + 1, 0, 0) : (v.b > 0 ? _Ver(0, v.b + 1, 0) : _Ver(0, 0, v.c + 1));
      return _Range(v, hi);
    }
    _Ver? lo;
    _Ver? hi;
    for (final m in RegExp(r'(>=|>|<=|<)\s*(\d+\.\d+\.\d+)').allMatches(s)) {
      final v = _Ver.parse(m.group(2)!);
      if (v == null) return null;
      final op = m.group(1)!;
      if (op.startsWith('>')) {
        lo = v;
      } else {
        hi = op == '<=' ? _Ver(v.a, v.b, v.c + 1) : v;
      }
    }
    if (lo != null || hi != null) return _Range(lo, hi);
    final exact = _Ver.parse(s);
    if (exact != null && RegExp(r'^\d').hasMatch(s)) return _Range(exact, _Ver(exact.a, exact.b, exact.c + 1));
    return null;
  }
}

/// يتحقق من حزم pubspec على pub.dev ويصحّح الإصدارات غير المتوافقة مع Dart الحالي.
class DependencyResolver {
  DependencyResolver(this._t);

  final HttpTransport _t;

  static const String _dartKey = 'compat.dart';
  static const String _dartTsKey = 'compat.dart.ts';
  static String? _dartMemo;
  static final Map<String, Map<String, dynamic>?> _pkgMemo = {};

  /// إصدار Dart في أحدث Flutter مستقر (يطابق ما يستخدمه البناء). مخزَّن 3 أيام.
  Future<String> dartVersion() async {
    if (_dartMemo != null) return _dartMemo!;
    String? cached;
    var fresh = false;
    try {
      final p = await SharedPreferences.getInstance();
      cached = p.getString(_dartKey);
      final ts = p.getInt(_dartTsKey) ?? 0;
      fresh = cached != null && DateTime.now().millisecondsSinceEpoch - ts < Duration(days: 3).inMilliseconds;
    } catch (_) {}
    if (fresh) return _dartMemo = cached!;
    try {
      final res = await _t.send(
        'GET',
        Uri.parse('https://storage.googleapis.com/flutter_infra_release/releases/releases_linux.json'),
        timeout: const Duration(seconds: 25),
        retries: 1,
      );
      if (res.statusCode == 200) {
        final d = jsonDecode(utf8.decode(res.bodyBytes));
        final hash = (d['current_release'] as Map?)?['stable'];
        for (final r in (d['releases'] as List)) {
          if (r is Map && r['hash'] == hash && r['channel'] == 'stable') {
            final v = _Ver.parse('${r['dart_sdk_version']}');
            if (v != null) {
              try {
                final p = await SharedPreferences.getInstance();
                await p.setString(_dartKey, v.toString());
                await p.setInt(_dartTsKey, DateTime.now().millisecondsSinceEpoch);
              } catch (_) {}
              return _dartMemo = v.toString();
            }
          }
        }
      }
    } catch (_) {}
    return _dartMemo = cached ?? '3.8.0';
  }

  Future<Map<String, dynamic>?> _pkg(String name) async {
    if (_pkgMemo.containsKey(name)) return _pkgMemo[name];
    try {
      final res = await _t.send(
        'GET',
        Uri.parse('https://pub.dev/api/packages/$name'),
        headers: const {'Accept': 'application/vnd.pub.v2+json'},
        timeout: const Duration(seconds: 20),
        retries: 1,
      );
      if (res.statusCode == 404) return _pkgMemo[name] = null;
      if (res.statusCode == 200) {
        final d = jsonDecode(utf8.decode(res.bodyBytes));
        if (d is Map<String, dynamic>) return _pkgMemo[name] = d;
      }
    } catch (_) {}
    // فشل الشبكة: لا نخزّن (نجرب لاحقاً) ونرجع «غير معروف» دون اتهام الحزمة.
    return <String, dynamic>{'_offline': true};
  }

  static bool _sdkOk(Object? env, _Ver dart) {
    final sdk = env is Map ? env['sdk'] : null;
    if (sdk is! String) return true;
    final r = _Range.parse(sdk);
    return r == null || r.contains(dart);
  }

  /// يفحص الحزم ويصحح pubspec.yaml. لا يغيّر شيئاً إن تعذر الوصول لـ pub.dev.
  Future<DepReport> resolve(List<ProjectFile> files) async {
    final idx = files.indexWhere((f) => f.path == 'pubspec.yaml');
    if (idx < 0) return DepReport(files: files);
    var text = files[idx].text;
    final deps = <String, String>{};
    try {
      final doc = loadYaml(text);
      if (doc is YamlMap) {
        for (final sec in const ['dependencies', 'dev_dependencies']) {
          final m = doc[sec];
          if (m is YamlMap) {
            for (final e in m.entries) {
              if (e.value is String && '${e.key}' != 'flutter') deps['${e.key}'] = e.value as String;
            }
          }
        }
      }
    } catch (_) {
      return DepReport(files: files);
    }
    if (deps.isEmpty) return DepReport(files: files);

    final dart = _Ver.parse(await dartVersion()) ?? _Ver(3, 8, 0);
    final names = deps.keys.take(40).toList();
    final data = await Future.wait(names.map(_pkg));
    final changes = <String>[];
    final unknown = <String>[];
    final want = Map<String, String>.of(deps);
    var checked = 0;
    for (var i = 0; i < names.length; i++) {
      final name = names[i];
      final d = data[i];
      if (d == null) {
        unknown.add(name);
        continue;
      }
      if (d['_offline'] == true) continue;
      checked++;
      final cur = deps[name]!;
      final range = _Range.parse(cur);
      if (range == null) continue;
      final cands = <_Ver>[];
      for (final v in (d['versions'] as List? ?? const [])) {
        if (v is! Map || v['retracted'] == true) continue;
        final ver = '${v['version']}';
        if (ver.contains('-')) continue;
        final pv = _Ver.parse(ver);
        if (pv == null) continue;
        final env = (v['pubspec'] as Map?)?['environment'];
        if (_sdkOk(env, dart)) cands.add(pv);
      }
      if (cands.isEmpty) continue;
      if (cands.any(range.contains)) continue;
      cands.sort();
      final best = cands.last;
      final re = RegExp('^(\\s{2}${RegExp.escape(name)}:)[ \\t]*(\\S[^\\n]*)?\$', multiLine: true);
      final m = re.firstMatch(text);
      if (m == null) continue;
      text = text.replaceRange(m.start, m.end, '${m.group(1)} ^$best');
      want[name] = '^$best';
      changes.add('$name: $cur ← ^$best');
    }

    // excel يلزمه archive 3، وimage بعد 4.3.0 يلزمه archive 4: نثبّت image على 4.3.0 فلا يحدث تعارض متكرر.
    if (RegExp(r'^\s{2}excel:', multiLine: true).hasMatch(text)) {
      final mi = RegExp(r'^(\s{2}image:)[ \t]*(\^?4\.\d+[^\n]*)$', multiLine: true).firstMatch(text);
      if (mi != null && (mi.group(2) ?? '').trim() != '4.3.0') {
        text = text.replaceRange(mi.start, mi.end, '${mi.group(1)} 4.3.0');
        want['image'] = '4.3.0';
        changes.add('image: ${mi.group(2)?.trim()} ← 4.3.0 (متوافق مع archive 3 الذي يتطلبه excel)');
      }
    }
    // قاعدة محلية فورية (تعمل حتى لو تعذّر الاتصال بـ pub.dev):
    // flutter_local_notifications 17 تتطلب timezone ^0.9، و18 تتطلب timezone ^0.9 أو ^0.10.
    final flnMatch = RegExp(r'^\s{2}flutter_local_notifications:[ \t]*(\S[^\n]*)?$', multiLine: true).firstMatch(text);
    final tzMatch = RegExp(r'^(\s{2}timezone:)[ \t]*(\S[^\n]*)?$', multiLine: true).firstMatch(text);
    if (flnMatch != null && tzMatch != null) {
      final flnVer = (flnMatch.group(1) ?? '').trim();
      final tzVer = (tzMatch.group(2) ?? '').trim();
      final is17 = RegExp(r'\^?17\.').hasMatch(flnVer);
      final is18 = RegExp(r'\^?18\.').hasMatch(flnVer);
      if (is17 && !RegExp(r'\^?0\.9\.').hasMatch(tzVer)) {
        text = text.replaceRange(tzMatch.start, tzMatch.end, '${tzMatch.group(1)} ^0.9.4');
        changes.add('timezone: $tzVer ← ^0.9.4 (متوافق مع flutter_local_notifications 17)');
      } else if (is18 && !RegExp(r'\^?0\.(?:9|10)\.').hasMatch(tzVer)) {
        text = text.replaceRange(tzMatch.start, tzMatch.end, '${tzMatch.group(1)} ^0.10.0');
        changes.add('timezone: $tzVer ← ^0.10.0 (متوافق مع flutter_local_notifications 18)');
      }
    }
    // تعارض بين حزمتين مُعلنتين (مثل: flutter_local_notifications 17 تحتاج timezone ^0.9 بينما المشروع يطلب ^0.11).
    for (var round = 0; round < 3; round++) {
      var changed = false;
      for (var i = 0; i < names.length; i++) {
        final a = names[i];
        final da = data[i];
        if (da == null || da['_offline'] == true) continue;
        final ra = _Range.parse(want[a]!);
        if (ra == null) continue;
        Map? va;
        _Ver? bestA;
        for (final v in (da['versions'] as List? ?? const [])) {
          if (v is! Map || v['retracted'] == true) continue;
          final ver = '${v['version']}';
          if (ver.contains('-')) continue;
          final pv = _Ver.parse(ver);
          if (pv == null || !ra.contains(pv)) continue;
          if (!_sdkOk((v['pubspec'] as Map?)?['environment'], dart)) continue;
          if (bestA == null || pv >= bestA) {
            bestA = pv;
            va = v;
          }
        }
        final reqs = (va?['pubspec'] as Map?)?['dependencies'];
        if (reqs is! Map) continue;
        for (var j = 0; j < names.length; j++) {
          final b = names[j];
          if (b == a) continue;
          final c = reqs[b];
          final db = data[j];
          if (c is! String || db == null || db['_offline'] == true) continue;
          final cr = _Range.parse(c);
          final rb = _Range.parse(want[b]!);
          if (cr == null || rb == null || cr.intersects(rb)) continue;
          _Ver? pick;
          for (final v in (db['versions'] as List? ?? const [])) {
            if (v is! Map || v['retracted'] == true) continue;
            final ver = '${v['version']}';
            if (ver.contains('-')) continue;
            final pv = _Ver.parse(ver);
            if (pv == null || !cr.contains(pv)) continue;
            if (!_sdkOk((v['pubspec'] as Map?)?['environment'], dart)) continue;
            if (pick == null || pv >= pick) pick = pv;
          }
          if (pick == null) continue;
          final re = RegExp('^(\\s{2}${RegExp.escape(b)}:)[ \\t]*(\\S[^\\n]*)?\$', multiLine: true);
          final m = re.firstMatch(text);
          if (m == null) continue;
          text = text.replaceRange(m.start, m.end, '${m.group(1)} ^$pick');
          changes.add('تعارض: $b ${want[b]} ← ^$pick (تطلبه $a)');
          want[b] = '^$pick';
          changed = true;
        }
      }
      if (!changed) break;
    }
    // flutter_localizations يثبّت إصدار intl: أي قيد آخر يسبب تعارضاً.
    if (RegExp(r'^\s{2}flutter_localizations:', multiLine: true).hasMatch(text)) {
      final m = RegExp(r'^(\s{2}intl:)[ \t]*(\S[^\n]*)?$', multiLine: true).firstMatch(text);
      if (m != null && (m.group(2) ?? '').trim() != 'any') {
        text = text.replaceRange(m.start, m.end, '${m.group(1)} any');
        changes.add('intl: ${m.group(2)?.trim()} ← any (يثبّته flutter_localizations)');
      }
    }
    // excel (وغيره) يثبّت archive 3 بإجبار؛ image 4.4+ يحتاج archive 4 فيفشل البناء (InputMemoryStream not found).
    final ov = text.indexOf('dependency_overrides:');
    if (ov >= 0) {
      final tail = text.substring(ov);
      final m = RegExp(r'^(  archive:\s*\^?3[^\n]*)$', multiLine: true).firstMatch(tail);
      if (m != null && !RegExp(r'^  image:', multiLine: true).hasMatch(tail)) {
        text = text.substring(0, ov) + tail.replaceRange(m.end, m.end, '\n  image: 4.3.0');
        changes.add('image: ثُبّت على 4.3.0 (متوافق مع archive 3 المُجبَر)');
      }
    }
    if (changes.isEmpty) return DepReport(files: files, unknown: unknown, checked: checked);
    final out = [...files];
    out[idx] = ProjectFile.text('pubspec.yaml', text);
    return DepReport(files: out, changes: changes, unknown: unknown, checked: checked);
  }
}

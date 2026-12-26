import 'package:flutter/material.dart';

import '../models/project_file.dart';
import '../services/file_exporter.dart';
import '../services/kotlin_release_info.dart';
import '../services/privacy_policy.dart';
import 'copyable_text.dart';

/// بطاقة تظهر تلقائياً فقط للمشاريع التي تستخدم تسجيل الدخول بحساب Google أو مزامنة Google Drive،
/// وتعرض اسم الحزمة الفعلي، بصمة SHA-1 الجاهزة للنسخ لمفتاح المصنع الثابت، وخطوات تفعيل الدخول للجمهور على Google Play.
class GooglePlaySyncReadinessCard extends StatelessWidget {
  const GooglePlaySyncReadinessCard({super.key, required this.files, this.appName});

  final List<ProjectFile> files;
  final String? appName;

  static const String _cloudCredentialsUrl = 'https://console.cloud.google.com/apis/credentials';
  // البصمة العامة (SHA-1) لشهادة التوقيع الثابتة في المصنع (tool/factory.keystore) — ليست كلمة مرور أو سراً.
  static const String _factoryUploadSha1 = '1D:AF:2C:86:CA:1E:F4:62:E6:A5:E7:C1:04:BB:13:D4:63:54:9D:AD';

  String _resolvePackageName() {
    for (final f in files) {
      if (f.path == 'tool/app_id.txt') {
        final v = f.text.trim();
        if (v.isNotEmpty) return v;
      }
    }
    final fromKotlin = KotlinReleaseInfo.read(files).applicationId?.trim();
    if (fromKotlin != null && fromKotlin.isNotEmpty) return fromKotlin;

    for (final f in files) {
      if (f.path == 'pubspec.yaml') {
        final m = RegExp(r'^name:\s*([A-Za-z0-9_]+)', multiLine: true).firstMatch(f.text);
        if (m != null) return 'com.example.${m.group(1)}';
      }
    }
    return 'com.example.app';
  }

  @override
  Widget build(BuildContext context) {
    final findings = PrivacyPolicy.scan(files);
    if (!findings.googleSync) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final pkg = _resolvePackageName();
    final isExamplePkg = pkg.startsWith('com.example.');

    return Card(
      color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.verified_user_outlined, color: theme.colorScheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'جاهزية دخول Google على Play Store',
                    style: theme.textTheme.titleMedium,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'اكتشفت أن المشروع يستخدم Google Sign-In أو مزامنة Drive (drive.appdata). انسخ القيمتين أدناه وسجّلهما مرة واحدة في Google Cloud ليعمل الدخول مباشرة عند كل مستخدم:',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            Text('اسم الحزمة (Package name):', style: theme.textTheme.labelMedium),
            CopyableText(
              pkg,
              ltr: true,
              style: const TextStyle(fontWeight: FontWeight.bold, fontFamily: 'monospace'),
            ),
            if (isExamplePkg) ...[
              const SizedBox(height: 2),
              Text(
                'تنبيه: اسم الحزمة يبدأ بـ com.example وترفضه Google Play. حدّد اسماً نهائياً من «جاهزية النشر» قبل رفع AAB للمتجر.',
                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error),
              ),
            ],
            const SizedBox(height: 8),
            Text('بصمة SHA-1 لمفتاح المصنع الثابت (جاهزة للنسخ):', style: theme.textTheme.labelMedium),
            const CopyableText(
              _factoryUploadSha1,
              ltr: true,
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, fontFamily: 'monospace'),
            ),
            const SizedBox(height: 8),
            Text(
              '1. في Google Cloud Console فعّل Google Drive API وأنشئ Android OAuth Client ID باسم الحزمة وبصمة SHA-1 أعلاه.\n'
              '2. عند الرفع على Google Play أضف client ثانٍ ببصمة Play App Signing SHA-1 من (Play Console ← App integrity ← App signing).\n'
              '3. في شاشة الموافقة (Audience) حوّل الحالة من Testing إلى In production وأضف رابط سياسة الخصوصية المولَّدة من البطاقة المجاورة.\n'
              '4. ملاحظة لمعمل الكمبيوتر: إن ظهر ApiException: 10 على تطبيق قديم مبني في الكاش، تحقق من applicationId الفعلي داخل C:\\buildfarm\\cache (أو امسح الكاش عند بناء AAB نهائي).',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: () => FileExporter.openUrl(_cloudCredentialsUrl),
              icon: const Icon(Icons.open_in_new, size: 18),
              label: const Text('فتح Google Cloud Console'),
            ),
          ],
        ),
      ),
    );
  }
}

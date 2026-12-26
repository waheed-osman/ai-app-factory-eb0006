import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/projects_controller.dart';
import '../services/google_sync.dart';

/// بطاقة تسجيل الدخول بحساب Google ومزامنة المشروعات عبر Google Drive AppData (أندرويد + ويندوز).
class GoogleSyncCard extends StatefulWidget {
  const GoogleSyncCard({super.key});

  @override
  State<GoogleSyncCard> createState() => _GoogleSyncCardState();
}

class _GoogleSyncCardState extends State<GoogleSyncCard> {
  String? _email;
  DateTime? _lastSync;
  bool _busy = false;
  bool _winConfigured = true;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final email = await GoogleSyncService.restoreSessionEmail();
    final last = await GoogleSyncService.lastSyncAt();
    final winCfg = GoogleSyncService.isWindowsDesktop
        ? await GoogleSyncService.hasWindowsOAuthConfig()
        : true;
    if (!mounted) return;
    setState(() {
      _email = email;
      _lastSync = last;
      _winConfigured = winCfg;
    });
  }

  void _toast(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: error ? Theme.of(context).colorScheme.error : null,
      ),
    );
  }

  String _fmt(DateTime dt) {
    final l = dt.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${l.year}/${two(l.month)}/${two(l.day)} ${two(l.hour)}:${two(l.minute)}';
  }

  Future<void> _configureWindowsOAuth() async {
    final idCtrl = TextEditingController();
    final secCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('إعداد دخول Google على ويندوز'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'أنشئ عميل OAuth من نوع Desktop app في نفس مشروع Google Cloud، والصق البيانات هنا (تُحفظ محلياً على جهازك فقط):',
              style: TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: idCtrl,
              decoration: const InputDecoration(
                labelText: 'Desktop Client ID',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: secCtrl,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'Client Secret (اختياري/موصى به)',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حفظ')),
        ],
      ),
    );
    if (ok == true && idCtrl.text.trim().isNotEmpty) {
      await GoogleSyncService.saveWindowsOAuthConfig(
        clientId: idCtrl.text,
        clientSecret: secCtrl.text,
      );
      if (!mounted) return;
      setState(() => _winConfigured = true);
      _toast('تم حفظ إعداد دخول ويندوز محلياً.');
    }
    idCtrl.dispose();
    secCtrl.dispose();
  }

  Future<void> _signIn() async {
    if (GoogleSyncService.isWindowsDesktop && !_winConfigured) {
      await _configureWindowsOAuth();
      if (!_winConfigured) return;
    }
    setState(() => _busy = true);
    try {
      final email = await GoogleSyncService.signInGetEmail();
      final last = await GoogleSyncService.lastSyncAt();
      if (!mounted) return;
      setState(() {
        _email = email;
        _lastSync = last;
      });
      _toast('تم تسجيل الدخول: $email');
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _signOut() async {
    setState(() => _busy = true);
    try {
      await GoogleSyncService.signOut();
      if (!mounted) return;
      setState(() => _email = null);
      _toast('تم تسجيل الخروج من حساب Google.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _upload() async {
    final projects = context.read<ProjectsController>();
    setState(() => _busy = true);
    try {
      final res = await GoogleSyncService.uploadBackup(projects);
      final last = await GoogleSyncService.lastSyncAt();
      if (!mounted) return;
      setState(() => _lastSync = last);
      _toast(res.message, error: !res.ok);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _download() async {
    final projects = context.read<ProjectsController>();
    setState(() => _busy = true);
    try {
      final res = await GoogleSyncService.downloadBackup(projects);
      final last = await GoogleSyncService.lastSyncAt();
      if (!mounted) return;
      setState(() => _lastSync = last);
      _toast(res.message, error: !res.ok);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final email = _email;
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.cloud_done_outlined, color: email != null ? cs.primary : cs.outline),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'مزامنة Google Drive بدون مفاتيح',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                      Text(
                        email == null
                            ? (GoogleSyncService.isWindowsDesktop
                                ? 'سجّل الدخول عبر المتصفح لحفظ واستعادة مشاريعك على ويندوز.'
                                : 'سجّل الدخول بحساب Google لحفظ واستعادة مشاريعك بين الأجهزة.')
                            : '$email${_lastSync == null ? '' : '\nآخر مزامنة: ${_fmt(_lastSync!)}'}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                if (email != null)
                  IconButton(
                    tooltip: 'تسجيل الخروج',
                    onPressed: _busy ? null : _signOut,
                    icon: const Icon(Icons.logout, size: 20),
                  ),
                if (GoogleSyncService.isWindowsDesktop && email == null)
                  IconButton(
                    tooltip: 'إعداد دخول ويندوز',
                    onPressed: _busy ? null : _configureWindowsOAuth,
                    icon: const Icon(Icons.settings_outlined, size: 20),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            if (email == null)
              FilledButton.tonalIcon(
                onPressed: _busy ? null : _signIn,
                icon: _busy
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.login),
                label: Text(
                  GoogleSyncService.isWindowsDesktop && !_winConfigured
                      ? 'إعداد دخول Google على ويندوز'
                      : 'تسجيل الدخول بحساب Google',
                ),
              )
            else
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.tonalIcon(
                    onPressed: _busy ? null : _upload,
                    icon: _busy
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.cloud_upload_outlined),
                    label: const Text('رفع إلى Drive'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _download,
                    icon: const Icon(Icons.cloud_download_outlined),
                    label: const Text('استعادة من Drive'),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

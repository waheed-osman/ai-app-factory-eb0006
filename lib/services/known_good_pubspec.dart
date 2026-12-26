import 'package:yaml/yaml.dart';

import '../models/project_file.dart';

/// آخر pubspec.yaml نجح بناؤه: نستخدمه كمرجع حتى لا «يرقّي» المصنع تلقائياً إصدارات حزم اشتغلت من قبل.
///
/// الفكرة: نحفظ pubspec الناجح بمفتاح اسم الحزمة (name في pubspec). وقبل البناء التالي، أي حزمة موجودة
/// في الاثنين بإصدار مختلف نعيد لها قيد الإصدار الذي نجح. الحزم الجديدة لا تتأثر.
/// لتعطيل الحماية لمشروع معيّن اكتب في pubspec.yaml سطر تعليق: `# factory:allow-upgrade`
class KnownGoodPubspec {
  const KnownGoodPubspec._();

  static const _sections = ['dependencies', 'dev_dependencies', 'dependency_overrides'];
  static const _optOut = 'factory:allow-upgrade';

  /// مفتاح التخزين = اسم الحزمة في pubspec (آمن كاسم ملف)، أو null إن لم يوجد.
  static String? keyOf(String pubspecText) {
    try {
      final doc = loadYaml(pubspecText);
      if (doc is! YamlMap) return null;
      final name = doc['name'];
      if (name is! String || name.trim().isEmpty) return null;
      return name.trim().replaceAll(RegExp(r'[^A-Za-z0-9_.-]'), '_');
    } catch (_) {
      return null;
    }
  }

  /// {القسم: {الحزمة: القيد}} للمدخلات النصية البسيطة فقط (name: constraint).
  static Map<String, Map<String, String>> parse(String text) {
    final out = <String, Map<String, String>>{};
    try {
      final doc = loadYaml(text);
      if (doc is! YamlMap) return out;
      for (final sec in _sections) {
        final m = doc[sec];
        if (m is! YamlMap) continue;
        final r = <String, String>{};
        for (final e in m.entries) {
          final k = '${e.key}';
          if (k == 'flutter' || k == 'flutter_localizations') continue;
          if (e.value is String) r[k] = e.value as String;
        }
        out[sec] = r;
      }
    } catch (_) {}
    return out;
  }

  /// يعيد إصدارات الحزم الموجودة في [goodText] إلى [files]. يرجع (الملفات، وصف التغييرات).
  static (List<ProjectFile>, List<String>) apply(List<ProjectFile> files, String goodText) {
    final i = files.indexWhere((f) => f.path == 'pubspec.yaml');
    if (i < 0 || goodText.trim().isEmpty) return (files, const <String>[]);
    var text = files[i].text;
    if (text.contains(_optOut)) return (files, const <String>[]);
    final good = parse(goodText);
    final cur = parse(text);
    final changes = <String>[];
    for (final sec in _sections) {
      final g = good[sec];
      final c = cur[sec];
      if (g == null || c == null) continue;
      for (final e in g.entries) {
        final now = c[e.key];
        if (now == null || now == e.value) continue;
        final updated = _replaceInSection(text, sec, e.key, e.value);
        if (updated == null) continue;
        text = updated;
        changes.add('${e.key}: $now ← ${e.value} (إصدار نجح بناؤه سابقاً)');
      }
    }
    if (changes.isEmpty) return (files, const <String>[]);
    final out = List<ProjectFile>.of(files);
    out[i] = ProjectFile.text('pubspec.yaml', text);
    return (out, changes);
  }

  /// يضع القيد بين علامتي اقتباس إن احتاج (مثل '>=2.3.3 <2.3.5')، وإلا يتركه كما هو (مثل ^1.2.3).
  static String _q(String c) {
    if (c == 'any' || RegExp(r'^\^?[0-9][0-9A-Za-z.+\-]*$').hasMatch(c)) return c;
    return "'${c.replaceAll("'", "''")}'";
  }

  static String? _replaceInSection(String text, String sec, String name, String constraint) {
    final lines = text.split('\n');
    final header = RegExp('^${RegExp.escape(sec)}:\\s*(#.*)?\$');
    final entry = RegExp('^  ${RegExp.escape(name)}:[ \\t]*(\\S[^\\n]*)?\$');
    var inSec = false;
    for (var i = 0; i < lines.length; i++) {
      final raw = lines[i];
      final l = raw.trimRight();
      if (header.hasMatch(l)) {
        inSec = true;
        continue;
      }
      if (inSec && l.isNotEmpty && !l.startsWith(' ') && !l.startsWith('#')) inSec = false;
      if (inSec && entry.hasMatch(l)) {
        final cr = raw.endsWith('\r') ? '\r' : '';
        lines[i] = '  $name: ${_q(constraint)}$cr';
        return lines.join('\n');
      }
    }
    return null;
  }
}

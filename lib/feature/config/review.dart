import 'package:arcane_launcher/model/config_document.dart';

import 'fields.dart';

/// Never display unparsed lines or raw comment diffs. Even free-form comments
/// pasted in the source view can contain connection strings.
List<String> compareConfigs(String original, String next) {
  final a = ConfigDocument.parse(original);
  final b = ConfigDocument.parse(next);
  final changes = <String>[];
  for (final key in {...a.byKey.keys, ...b.byKey.keys}) {
    final left = a.byKey[key] ?? [];
    final right = b.byKey[key] ?? [];
    for (var i = 0; i < left.length || i < right.length; i++) {
      final before = i < left.length ? left[i] : null;
      final after = i < right.length ? right[i] : null;
      if (before?.value == after?.value) continue;
      String show(ConfigEntry? e) => e == null ? '—' : safeValue(e);
      changes.add(
        'L${(after ?? before!).number}  $key    ${show(before)}  →  ${show(after)}',
      );
    }
  }
  if (original != next) {
    String structure(ConfigDocument doc) {
      for (final e in doc.entries) {
        e.updateDisplayValue('…');
      }
      return doc.source;
    }

    if (changes.isEmpty || structure(a) != structure(b)) {
      changes.add('Source layout, comments or keys changed. Review in Source.');
    }
  }
  return changes;
}

List<String> configProblems(ConfigDocument doc, {bool duplicates = true}) => [
  for (final item in doc.problems.entries) 'L${item.key} · ${item.value}',
  if (duplicates)
    for (final key in doc.duplicates)
      '$key · duplicate at ${doc.byKey[key]!.map((e) => "L${e.number}").join(", ")}',
];

void validateEdits(ConfigDocument doc, ConfigFields fields) {
  final next = ConfigDocument.parse(doc.source);
  final before = ConfigDocument.parse(doc.baseline);
  if (next.problems.isNotEmpty) throw StateError(configProblems(next).first);
  if (doc.entries.length != next.entries.length) {
    throw StateError('Check line breaks in Source.');
  }
  for (final key in next.duplicates) {
    final left = before.byKey[key] ?? [];
    final right = next.byKey[key]!;
    if (left.length != right.length ||
        right.indexed.any((pair) => pair.$2.value != left[pair.$1].value)) {
      throw StateError(
        'Resolve duplicate $key in Source before changing its value.',
      );
    }
  }
  for (final (i, e) in doc.entries.indexed) {
    if (e.value != next.entries[i].value || e.key != next.entries[i].key) {
      throw StateError('L${e.number} · Review quoting in Source.');
    }
    if (!e.isModified) continue;
    final issue = fields[e.key].validate(e.displayValue);
    if (issue != null) throw StateError('L${e.number} · ${e.key} · $issue');
  }
}

class TemplateDiff {
  TemplateDiff(this.live, this.template);
  final ConfigDocument? live, template;
  late final missing =
      template?.entries
          .where((e) => live?.byKey.containsKey(e.key) != true)
          .toList() ??
      [];
  late final extra =
      live?.entries
          .where((e) => template != null && !template!.byKey.containsKey(e.key))
          .toList() ??
      [];

  /// Only hint at a possible rename. No user value is copied or removed.
  Iterable<String> get renames sync* {
    String normalize(String name) =>
        name.toLowerCase().replaceAll(RegExp('[^a-z0-9]'), '');
    for (final old in extra) {
      for (final added in missing) {
        final a = normalize(old.key), b = normalize(added.key);
        if (a == b ||
            (a.length >= 4 &&
                b.length >= 4 &&
                (a.endsWith(b) || b.endsWith(a))) ||
            (old.description.length >= 12 &&
                old.description == added.description)) {
          yield '${old.key} → ${added.key}';
        }
      }
    }
  }

  String? get proposed {
    if (live == null) return template?.source;
    if (missing.isEmpty) return null;
    final original = live!.source;
    final newline = live!.entries.isEmpty && original.isEmpty
        ? template!.newline
        : live!.newline;
    final out = StringBuffer(original);
    if (original.isNotEmpty &&
        !original.endsWith('\n') &&
        !original.endsWith('\r')) {
      out.write(newline);
    }
    for (final e in missing) {
      for (final comment in e.comments) {
        out.write('$comment$newline');
      }
      out.write('${e.assignment}$newline');
    }
    return out.toString();
  }
}

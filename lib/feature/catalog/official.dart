import 'catalog.dart';

/// The website groups repositories by GitHub topic. A project can occur in
/// several lists. Keep all of its topics and never infer build compatibility.
CatalogData parseOfficial(Fields json) {
  const invalid = FormatException('Unrecognized AzerothCore Catalogue data.');
  final orgs = json['organizations'];
  if (orgs is! Fields || orgs['azerothcore'] is! Fields) throw invalid;
  final categories = orgs['azerothcore'] as Fields;
  final entries = <int, Fields>{};
  for (final group in categories.entries) {
    if (group.value is! List) throw invalid;
    for (final row in group.value as List) {
      if (row is! Fields || row['owner'] is! Fields) throw invalid;
      final id = row['id'], name = row['name'], author = row['owner']['login'];
      final topics = row['topics'], stars = row['stargazers_count'];
      final fullName = '$author/$name';
      if (id is! int ||
          id <= 0 ||
          name is! String ||
          author is! String ||
          !RegExp(r'^[a-zA-Z0-9-]+/[\w.-]+$').hasMatch(fullName) ||
          row['full_name'] != fullName ||
          row['html_url'] != 'https://github.com/$fullName' ||
          row['default_branch'] is! String ||
          (row['description'] ?? '') is! String ||
          stars is! int ||
          stars < 0 ||
          topics is! List ||
          topics.any((t) => t is! String)) {
        throw invalid;
      }
      final record = entries.putIfAbsent(
        id,
        () => {
          'id': 'github-$id',
          'name': name,
          'author': author,
          'description': row['description'] ?? '',
          'repository': {
            'url': row['html_url'],
            'branch': row['default_branch'],
          },
          'stars': stars,
          'topics': topics,
          'categories': <String>[],
        },
      );
      if (record['repository']['url'] != row['html_url'] ||
          record['categories'].contains(group.key)) {
        throw invalid;
      }
      record['categories'].add(group.key);
    }
  }
  if (entries.isEmpty) throw invalid;
  final resources = <String, CatalogResource>{};
  for (final data in entries.values) {
    final resource = CatalogResource(
      data['categories'].contains('azerothcore-module')
          ? ResourceKind.modules
          : ResourceKind.tools,
      data,
    );
    resources[resource.key] = resource;
  }
  return CatalogData('azerothcore', SourceType.official.label, resources);
}

import 'dart:convert';
import 'dart:io';

import 'package:arcane_launcher/core/service_log.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory root;
  late File file;
  late LogTail reader;
  late List<(String, bool)> lines;
  var fileId = 1;

  setUp(() {
    root = Directory.systemTemp.createTempSync('Arcane logs ');
    file = File(p.join(root.path, 'log.txt'));
    lines = [];
    reader = LogTail(file.path, (_) => fileId, (batch, fresh) {
      lines.addAll(batch.map((text) => (text, fresh)));
    });
  });
  tearDown(() => root.delete(recursive: true));

  test('nonexistent log, split UTF-8 and split CRLF', () async {
    await reader.poll();
    final bytes = utf8.encode('就绪了\r\n');
    for (final byte in bytes) {
      file.writeAsBytesSync([byte], mode: FileMode.append);
      await reader.poll();
    }
    expect(lines, [('就绪了', true)]);
    await reader.poll();
    expect(lines.length, 1);
  });

  test(
    'rewrite, replacement with same length and incomplete historical lines',
    () async {
      file.writeAsStringSync('old\n');
      await reader.poll();
      file.writeAsStringSync('old ready\nnew');
      await reader.poll();
      file.deleteSync();
      await reader.poll();
      fileId++;
      file.writeAsStringSync('old ready\nnew');
      await reader.poll();
      file.writeAsStringSync(' fresh\n', mode: FileMode.append);
      await reader.poll();
      expect(lines, [
        ('old ready', false),
        ('new', false),
        ('old ready', false),
        ('new', false),
        (' fresh', true),
      ]);
    },
  );

  test(
    'truncation to zero resets the offset and allows later appends',
    () async {
      file.writeAsStringSync('historical ready\n');
      await reader.poll();
      file.writeAsStringSync('');
      await reader.poll();
      file.writeAsStringSync('new ready\n');
      await reader.poll();
      expect(lines, [('new ready', true)]);
    },
  );

  test('long lines, malformed bytes and sensitive fields are bounded in history and live logs', () async {
    await reader.poll();
    file.writeAsStringSync('${'a' * 120000}\nLoginDatabaseInfo = secret\n');
    file.writeAsBytesSync([255, 10], mode: FileMode.append);
    await reader.poll();
    expect(lines.first.$1.length, 4096);
    expect(lines[1].$1, '[sensitive line omitted]');
    expect(lines.last.$1, '\uFFFD');
    expect(await logHistory(file.path), lines.map((e) => e.$1));
    file.writeAsStringSync(
      'Account = private\nBot.Token = private\n127.0.0.1;3306;private;private;auth\n',
    );
    expect(
      await logHistory(file.path),
      everyElement('[sensitive line omitted]'),
    );
    file.writeAsStringSync('line\n' * 10000);
    expect(await logHistory(file.path), hasLength(500));
  });
}

import 'dart:convert';
import 'dart:io';
import 'dart:math';

const maxLogLines = 500;
const _maxLine = 4096;
const _block = 65536;

final _sensitive = RegExp(
  r'(password|passwd|databaseinfo|totpmastersecret|://[^/ ]+@|'
  r'(?:account|user(?:name)?|token|secret|pwd|api[._-]?key|connectionstring)\s*[:=]|'
  r';\d+;[^;]*;[^;]*;)',
  caseSensitive: false,
);

String _safe(String line) {
  if (_sensitive.hasMatch(line)) {
    return '[sensitive line omitted]';
  }
  return line.length > _maxLine ? line.substring(0, _maxLine) : line;
}

/// Separate decoder and partial line per stream. Never join stdout to stderr.
class LogDecoder {
  LogDecoder(this.onLines) {
    _sink = const Utf8Decoder(allowMalformed: true)
        .startChunkedConversion(StringConversionSink.fromStringSink(_buffer));
  }
  final void Function(List<String>) onLines;
  final StringBuffer _buffer = StringBuffer();
  late final ByteConversionSink _sink;
  String _partial = '';

  void add(List<int> bytes, {bool end = false}) {
    _sink.add(bytes);
    if (end) _sink.close();
    final text = _partial + _buffer.toString();
    _buffer.clear();
    final lines = text.split('\n');
    _partial = lines.removeLast();
    if (end && _partial.isNotEmpty) lines.add(_partial);
    if (_partial.length > _maxLine) {
      _partial = _partial.substring(_partial.length - _maxLine);
    }
    if (lines.isNotEmpty) {
      onLines(
        lines
            .map(
              (s) => _safe(s.endsWith('\r') ? s.substring(0, s.length - 1) : s),
            )
            .toList(),
      );
    }
  }
}

Future<List<String>> logHistory(String path) async {
  if (path.isEmpty) return [];
  final file = File(path);
  try {
    if (!await file.exists()) return [];
    final end = await file.length();
    final bytes = await file
        .openRead(max(0, end - _block), end)
        .expand((b) => b)
        .toList();
    final result = <String>[];
    LogDecoder(result.addAll).add(bytes, end: true);
    return result.skip(max(0, result.length - maxLogLines)).toList();
  } on FileSystemException {
    return ['Cannot read $path'];
  }
}

/// The first read only records EOF. Check both file ID and a small suffix:
/// truncate-and-rewrite may exceed the previous length between two reads.
class LogTail {
  LogTail(String path, this.fileId, this.onLines) : file = File(path);
  final File file;
  final Object? Function(String) fileId;
  final void Function(List<String>, bool fresh) onLines;
  int _offset = 0;
  // String code units provide exact byte equality even across a UTF-8 split.
  String _anchor = '';
  Object? _id;
  bool _initialized = false;
  bool _reading = false;
  late LogDecoder _decoder = LogDecoder((lines) => onLines(lines, true));

  Future<void> poll() async {
    if (_reading) return;
    _reading = true;
    RandomAccessFile? input;
    try {
      if (!await file.exists()) {
        _initialized = true;
        return;
      }
      final identity = fileId(file.path);
      input = await file.open();
      final end = await input.length();
      if (!_initialized) {
        _offset = end;
        _id = identity;
        await input.setPosition(max(0, end - 64));
        _anchor = String.fromCharCodes(await input.read(min(end, 64)));
        _initialized = true;
        return;
      }
      var reset = (_id != null && identity != _id) || end < _offset;
      if (!reset && _anchor.isNotEmpty) {
        await input.setPosition(_offset - _anchor.length);
        reset =
            _anchor != String.fromCharCodes(await input.read(_anchor.length));
      }
      if (!reset && end == _offset) return;
      final from = reset || end - _offset > _block
          ? max(0, end - _block)
          : _offset;
      await input.setPosition(from);
      final bytes = await input.read(end - from);
      if (fileId(file.path) != identity || bytes.length != end - from) return;
      if (reset || from != _offset) {
        // A replacement could itself be an old file. Show its contents but
        // never let the first snapshot authorize a client launch.
        _decoder = LogDecoder((lines) => onLines(lines, true));
        _anchor = '';
      }
      _id = identity;
      _offset = end;
      if (bytes.isEmpty) return;
      final suffix =
          _anchor + String.fromCharCodes(bytes, max(0, bytes.length - 64));
      _anchor = suffix.substring(max(0, suffix.length - 64));
      if (reset) {
        LogDecoder((lines) => onLines(lines, false)).add(bytes, end: true);
      } else {
        _decoder.add(bytes);
      }
    } on FileSystemException {
      // Missing, locked or rotating. Keep the last known cursor.
    } finally {
      try {
        await input?.close();
      } on FileSystemException {
        // The file may have disappeared.
      }
      _reading = false;
    }
  }
}

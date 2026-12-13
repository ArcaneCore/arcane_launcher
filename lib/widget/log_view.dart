import 'dart:io';

import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/widget/card.dart';
import 'package:arcane_launcher/widget/run_action.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

class ArcaneLogView extends StatefulWidget {
  const ArcaneLogView({
    super.key,
    required this.watermark,
    required this.logs,
    this.path = '',
  });

  final String watermark;
  final List<String> logs;
  final String path;

  @override
  State<ArcaneLogView> createState() => _ArcaneLogViewState();
}

class _ArcaneLogViewState extends State<ArcaneLogView> {
  final _scroll = ScrollController();
  List<String>? _paused;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    final path = widget.path;
    if (!await File(path).exists()) {
      throw FileSystemException('Log not found', path);
    }
    // Open as text even when the configured path has an executable extension.
    await Process.start(
      p.join(Platform.environment['SystemRoot']!, 'System32', 'notepad.exe'),
      [path],
      mode: ProcessStartMode.detached,
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final lines = _paused ?? widget.logs;
    return ArcaneCard(
      child: Stack(
        children: [
          Center(
            child: Text(
              widget.watermark,
              maxLines: 1,
              style: Arcane.watermark(cs)
                  .copyWith(overflow: TextOverflow.ellipsis),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 44),
            child: NotificationListener<ScrollUpdateNotification>(
              onNotification: (event) {
                if (_paused == null && event.metrics.pixels > 0) {
                  setState(() => _paused = lines);
                }
                return false;
              },
              child: SelectionArea(
                child: ListView.builder(
                  controller: _scroll,
                  reverse: true,
                  itemCount: lines.length,
                  itemBuilder: (context, index) =>
                      Text(lines[lines.length - 1 - index]),
                ),
              ),
            ),
          ),
          Positioned(
            right: 0,
            top: 0,
            bottom: 0,
            child: SingleChildScrollView(
              child: Column(
                children: [
                  IconButton(
                    tooltip: _paused == null ? 'Pause log' : 'Jump to latest',
                    icon: Icon(
                      _paused == null
                          ? Icons.pause
                          : Icons.vertical_align_bottom,
                    ),
                    onPressed: () {
                      if (_paused != null && _scroll.hasClients) {
                        _scroll.jumpTo(0);
                      }
                      setState(() => _paused = _paused == null ? lines : null);
                    },
                  ),
                  if (widget.path.isNotEmpty && Platform.isWindows)
                    IconButton(
                      tooltip: 'Open original log',
                      icon: const Icon(Icons.open_in_new),
                      onPressed: () => runAction(context, _open),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

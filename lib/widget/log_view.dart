import 'dart:io';

import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/widget/run_action.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

/// One view per service, kept alive under the log tabs. Scrolling up freezes
/// a snapshot so the bounded buffer cannot evict text being selected.
class ArcaneLogView extends StatefulWidget {
  const ArcaneLogView({
    super.key,
    required this.watermark,
    required this.logs,
    this.path = '',
    this.history = false,
    this.live = false,
    this.reason = '',
  });
  final String watermark;
  final List<String> logs;
  final String path;
  final bool history, live;
  final String reason;
  @override
  State<ArcaneLogView> createState() => _ArcaneLogViewState();
}

class _ArcaneLogViewState extends State<ArcaneLogView>
    with AutomaticKeepAliveClientMixin {
  final _scroll = ScrollController();
  List<String>? _paused;

  @override
  bool get wantKeepAlive => true;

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
    await Process.start(
      p.join(Platform.environment['SystemRoot']!, 'System32', 'notepad.exe'),
      [path],
      mode: ProcessStartMode.detached,
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final cs = Theme.of(context).colorScheme;
    final lines = _paused ?? widget.logs;
    final paused = _paused != null;
    final status = paused
        ? 'Paused'
        : widget.history
        ? 'History'
        : widget.live
        ? 'Live'
        : 'Output';
    return Column(
      children: [
        if (widget.reason.isNotEmpty)
          Material(
            color: cs.errorContainer,
            child: ListTile(
              dense: true,
              title: Text(
                widget.reason,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: cs.onErrorContainer),
              ),
              trailing: Icon(
                LucideIcons.circleAlert,
                size: 16,
                color: cs.onErrorContainer,
              ),
              onTap: () => showDialog<void>(
                context: context,
                builder: (context) => AlertDialog(
                  title: Text(widget.watermark),
                  content: SingleChildScrollView(
                    child: SelectableText(widget.reason),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('Close'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        Expanded(
          child: ColoredBox(
            color: cs.surfaceContainerLow,
            child: SizedBox.expand(
              child: lines.isEmpty
                  ? Center(
                      child: SingleChildScrollView(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              LucideIcons.squareTerminal,
                              size: 30,
                              color: cs.outline,
                            ),
                            const SizedBox(height: 10),
                            Text(
                              'No ${widget.watermark} output yet',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: cs.onSurfaceVariant),
                            ),
                          ],
                        ),
                      ),
                    )
                  : NotificationListener<ScrollUpdateNotification>(
                      onNotification: (event) {
                        if (_paused == null && event.metrics.pixels > 0) {
                          setState(() => _paused = lines);
                        }
                        return false;
                      },
                      child: SelectionArea(
                        child: Scrollbar(
                          controller: _scroll,
                          child: Align(
                            alignment: Alignment.topLeft,
                            child: ListView.builder(
                              // Anchor short logs at the top while keeping the
                              // newest row at scroll offset zero for long logs.
                              shrinkWrap: lines.length <= 32,
                              controller: _scroll,
                              reverse: true,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 18,
                                vertical: 14,
                              ),
                              itemCount: lines.length,
                              itemBuilder: (context, index) {
                                final line = lines[lines.length - 1 - index];
                                return Text(
                                  line,
                                  style: TextStyle(
                                    fontFamily: 'Consolas',
                                    fontFamilyFallback: const [
                                      'Microsoft YaHei UI',
                                    ],
                                    fontSize: 13,
                                    height: 1.6,
                                    color: line.contains('[ERROR]')
                                        ? cs.error
                                        : cs.onSurface,
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                      ),
                    ),
            ),
          ),
        ),
        const Divider(),
        Padding(
          padding: const EdgeInsets.only(left: 16, right: 8),
          child: Row(
            children: [
              Icon(
                paused
                    ? LucideIcons.pause
                    : widget.live
                    ? LucideIcons.activity
                    : LucideIcons.fileText,
                size: 14,
                color: widget.live && !paused
                    ? Arcane.positive(cs)
                    : cs.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '$status  ·  ${lines.length} ${lines.length == 1 ? 'line' : 'lines'}',
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              IconButton(
                tooltip: paused ? 'Jump to latest' : 'Pause log',
                icon: Icon(
                  paused ? LucideIcons.chevronsDown : LucideIcons.pause,
                  size: 17,
                ),
                onPressed: () {
                  if (paused && _scroll.hasClients) _scroll.jumpTo(0);
                  setState(() => _paused = paused ? null : lines);
                },
              ),
              if (widget.path.isNotEmpty && Platform.isWindows)
                IconButton(
                  tooltip: 'Open original log',
                  icon: const Icon(LucideIcons.externalLink, size: 17),
                  onPressed: () => runAction(context, _open),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

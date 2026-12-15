import 'dart:io';

import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/widget/controls.dart';
import 'package:arcane_launcher/widget/dialog/panel.dart';
import 'package:arcane_launcher/widget/page_layout.dart';
import 'package:arcane_launcher/widget/run_action.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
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
  static final _clock = RegExp(r'^\d\d:\d\d:\d\d\s+');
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
    final cs = Arcane.of(context).colorScheme;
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
          ColoredBox(
            color: cs.errorContainer,
            child: ActionRow(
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
              onTap: () => showPanel<void>(
                context: context,
                builder: (context) => ReviewPanel(
                  title: Text(widget.watermark),
                  content: SingleChildScrollView(
                    child: CopyText(widget.reason),
                  ),
                  actions: [
                    ArcaneButton(
                      tone: ButtonTone.quiet,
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
            color: cs.field.withValues(alpha: .46),
            child: SizedBox.expand(
              child: lines.isEmpty
                  ? EmptyState(
                      LucideIcons.squareTerminal,
                      'No ${widget.watermark} output yet',
                    )
                  : NotificationListener<ScrollUpdateNotification>(
                      onNotification: (event) {
                        if (_paused == null && event.metrics.pixels > 0) {
                          setState(() => _paused = lines);
                        }
                        return false;
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        child: CopyRegion(
                          child: CupertinoScrollbar(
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
                                  vertical: 2,
                                ),
                                itemCount: lines.length,
                                itemBuilder: (context, index) {
                                  final line = lines[lines.length - 1 - index];
                                  final stamp = _clock.firstMatch(line);
                                  final style = Arcane.code.copyWith(
                                    fontSize: 14,
                                    height: 1.65,
                                    color: line.contains('[ERROR]')
                                        ? cs.error
                                        : cs.onSurface,
                                  );
                                  if (stamp == null) {
                                    return Text(line, style: style);
                                  }
                                  return Text.rich(
                                    TextSpan(
                                      children: [
                                        TextSpan(
                                          text: stamp[0],
                                          style: TextStyle(
                                            color: cs.brass,
                                            fontFeatures: const [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                        ),
                                        TextSpan(
                                          text: line.substring(stamp.end),
                                        ),
                                      ],
                                    ),
                                    style: style,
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
        ),
        const Hairline(),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 4, 10, 4),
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
                  style: Arcane.of(context).textTheme.bodySmall,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              ArcaneIconButton(
                semanticLabel: paused ? 'Jump to latest' : 'Pause log',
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
                ArcaneIconButton(
                  semanticLabel: 'Open original log',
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

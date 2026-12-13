import 'package:arcane_launcher/model/config_document.dart';
import 'package:arcane_launcher/page/setting/component/server.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/view_model/config_view_model.dart';
import 'package:arcane_launcher/widget/config_form.dart';
import 'package:arcane_launcher/widget/controls.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:path/path.dart' as p;

/// Loads the active server's config file when opened and edits it as a form.
class ServerConfigPage extends StatefulWidget {
  const ServerConfigPage({
    super.key,
    required this.viewModel,
    required this.server,
  });

  final ConfigViewModel viewModel;
  final ServerEntity server;

  @override
  State<ServerConfigPage> createState() => _ServerConfigPageState();
}

class _ServerConfigPageState extends State<ServerConfigPage> {
  ConfigDocument? _document;
  String? _error;
  bool _loading = true;

  late final ServerEntity _server = widget.server.copyWith();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final document = await widget.viewModel.fetchConfig(_server);
      if (!mounted) return;
      setState(() {
        _document = document;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = 'Failed to read config: $error';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CupertinoActivityIndicator());
    final document = _document;
    if (document == null) {
      return Center(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                LucideIcons.fileCog,
                size: 32,
                color: Arcane.of(context).colorScheme.outline,
              ),
              const SizedBox(height: 12),
              CopyText(
                _error ?? 'Choose a configuration file for ${_server.name}.',
              ),
              const SizedBox(height: 16),
              ArcaneButton(
                onPressed: () => showServerEditor(
                  context,
                  server: widget.server,
                  focus: widget.server.local
                      ? ServerField.service(widget.viewModel.kind, config: true)
                      : ServerField.name,
                ),
                child: const Text('Edit instance'),
              ),
            ],
          ),
        ),
      );
    }
    final path = widget.viewModel.config(_server);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(
              LucideIcons.fileText,
              size: 15,
              color: Arcane.of(context).colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: ArcaneHint(
                message: path,
                child: Text(
                  '${_server.name}  /  ${p.basename(path)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Arcane.of(context).textTheme.bodySmall,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Expanded(
          child: ConfigForm(
            document: document,
            onSave: _save,
            onEdited: () => widget.viewModel.remember(_server, document),
          ),
        ),
      ],
    );
  }

  Future<void> _save() async {
    try {
      await widget.viewModel.storeConfig(_server, _document!);
      if (!mounted) return;
      showFeedback(context, 'Saved · ${_server.name}');
    } catch (error) {
      if (mounted) {
        showFeedback(context, 'Save failed: $error', error: true);
      }
      rethrow;
    }
  }
}

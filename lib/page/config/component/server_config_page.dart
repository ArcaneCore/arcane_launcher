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
    this.module,
  });

  final ConfigViewModel viewModel;
  final ServerEntity server;
  final String? module;

  @override
  State<ServerConfigPage> createState() => _ServerConfigPageState();
}

class _ServerConfigPageState extends State<ServerConfigPage> {
  ConfigDocument? _document;
  String _path = '';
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
      _path = widget.viewModel.documentPath(_server, widget.module);
      final document = await widget.viewModel.fetchConfig(
        _server,
        module: widget.module,
      );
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
                size: 30,
                color: Arcane.of(context).colorScheme.brass,
              ),
              const SizedBox(height: 12),
              CopyText(
                _error ?? 'Choose a configuration file for ${_server.name}.',
              ),
              const SizedBox(height: 16),
              ArcaneButton(
                tone: ButtonTone.primary,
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
    final path = _path;
    return ConfigForm(
      document: document,
      fileName: '${_server.name}  /  ${p.basename(path)}',
      path: path,
      onSave: _save,
      onEdited: () =>
          widget.viewModel.remember(_server, document, module: widget.module),
    );
  }

  Future<void> _save() async {
    try {
      await widget.viewModel.storeConfig(
        _server,
        _document!,
        module: widget.module,
      );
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

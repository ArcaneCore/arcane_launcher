import 'package:arcane_launcher/feature/config/review.dart';
import 'package:arcane_launcher/feature/config/transaction.dart';
import 'package:arcane_launcher/model/config_document.dart';
import 'package:arcane_launcher/page/setting/component/server.dart';
import 'package:arcane_launcher/schema/server.dart';
import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/view_model/config_view_model.dart';
import 'package:arcane_launcher/widget/config_form.dart';
import 'package:arcane_launcher/widget/controls.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:path/path.dart' as p;

import 'config_review.dart';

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
    widget.viewModel.refresh.addListener(_refresh);
    _load();
  }

  @override
  void dispose() {
    widget.viewModel.refresh.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (_document?.hasChanges != true) _load(reload: true);
  }

  Future<void> _load({bool reload = false}) async {
    if (reload) setState(() => _loading = true);
    try {
      _path = widget.viewModel.documentPath(_server, widget.module);
      final document = await widget.viewModel.fetchConfig(
        _server,
        module: widget.module,
        reload: reload,
      );
      if (!mounted) return;
      setState(() {
        _document = document;
        _error = null;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error is FormatException
            ? 'Read-only · Cannot safely decode this configuration as UTF-8.'
            : 'Cannot read the active configuration. Check the path and access, or review Templates.';
        _loading = false;
      });
      if (_document != null) {
        showFeedback(context, '$_error Draft retained.', error: true);
      }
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
              if (_server.local && _server.root.isNotEmpty)
                ArcaneButton(
                  onPressed: _templates,
                  child: const Text('Templates'),
                ),
              const SizedBox(height: 8),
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
    final session = widget.viewModel.session(document);
    return ConfigForm(
      key: ObjectKey(document),
      document: document,
      fields: session.fields,
      template: session.template,
      warning: session.warning,
      onDefault: () => session.usedDefault = true,
      onTemplates: _server.local ? _templates : null,
      onReload: () => _reload(),
      onReview: _review,
      fileName: '${_server.name}  /  ${p.basename(path)}',
      path: path,
      onSave: _save,
      onEdited: () =>
          widget.viewModel.remember(_server, document, module: widget.module),
    );
  }

  Future<void> _templates() async {
    try {
      final plan = await widget.viewModel.inspect(_server);
      if (!mounted) return;
      final transfer = await reviewTemplates(context, plan);
      if (transfer == null || !mounted) return;
      final backup = await widget.viewModel.synchronize(
        plan,
        transferAuth: transfer,
      );
      if (mounted) showFeedback(context, 'Synchronized · Backup in $backup');
    } catch (e) {
      if (mounted) {
        showFeedback(
          context,
          e is StateError
              ? e.message
              : 'Cannot synchronize. Check permissions, paths and backups.',
          error: true,
        );
      }
    }
  }

  Future<void> _reload({bool conflict = false}) async {
    final doc = _document!;
    if (doc.hasChanges || conflict) {
      String? disk;
      try {
        widget.viewModel.servers.repository.paths.checkTarget(
          _server.root,
          _path,
        );
        disk = ConfigSnapshot.read(_path).text;
      } catch (_) {
        // A removed, linked or undecodable file cannot replace the draft.
      }
      final confirm = await reviewConfig(
        context,
        title: conflict ? 'Configuration changed on disk' : 'Unsaved draft',
        path: _path,
        lines: [
          'Switching tabs or instances keeps the draft in memory until you close the launcher.',
          if (disk == null)
            'Cannot read the disk copy. Restore the original file to reload it.'
          else ...[
            'Disk → draft. Reloading discards unsaved edits.',
            ...compareConfigs(disk, doc.source),
          ],
        ],
        action: disk == null ? 'Retry' : 'Discard and reload',
        danger: disk != null,
      );
      if (!mounted || confirm != true) return;
      if (disk == null) return _reload(conflict: true);
    }
    await _load(reload: true);
  }

  Future<bool> _review() async {
    final doc = _document!;
    try {
      widget.viewModel.preflight(_server, doc, module: widget.module);
    } on ConfigConflict {
      await _reload(conflict: true);
      return false;
    }
    if (!mounted) return false;
    final session = widget.viewModel.session(doc);
    final source = doc.source;
    final confirmed = await reviewConfig(
      context,
      title: 'Save changes · ${_server.name}',
      path: _path,
      lines: [
        if (session.usedDefault) 'Defaults from ${p.basename(_path)}.dist',
        ...compareConfigs(doc.baseline, source),
      ],
      action: 'Confirm save',
      save: true,
    );
    return mounted && confirmed == true && doc.source == source;
  }

  Future<void> _save() async {
    try {
      final backup = await widget.viewModel.storeConfig(
        _server,
        _document!,
        module: widget.module,
      );
      if (!mounted) return;
      showFeedback(context, 'Saved · Backup in $backup');
    } on ConfigConflict {
      if (mounted) await _reload(conflict: true);
      rethrow;
    }
  }
}

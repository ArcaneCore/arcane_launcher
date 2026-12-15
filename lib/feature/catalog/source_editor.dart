import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/widget/controls.dart';
import 'package:arcane_launcher/widget/dialog/panel.dart';
import 'package:arcane_launcher/widget/form_item.dart';
import 'package:arcane_launcher/widget/input.dart';
import 'package:arcane_launcher/widget/page_layout.dart';
import 'package:file_picker/file_picker.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:signals/signals_flutter.dart';

import 'catalog.dart';
import 'catalog_manager.dart';

class SourceEditor extends StatefulWidget {
  const SourceEditor(this.manager, {this.source, super.key});
  final CatalogManager manager;
  final CatalogSource? source;

  @override
  State<SourceEditor> createState() => _SourceEditorState();
}

class _SourceEditorState extends State<SourceEditor> {
  late SourceType type = widget.source?.type ?? SourceType.local;
  late final address = TextEditingController(text: widget.source?.address);
  late final ref = TextEditingController(text: widget.source?.ref ?? 'main');
  CatalogPreview? preview;
  String? error;
  bool busy = false;

  @override
  void dispose() {
    address.dispose();
    ref.dispose();
    super.dispose();
  }

  Future<void> advance() async {
    if (busy) return;
    setState(() {
      error = null;
      busy = true;
    });
    try {
      if (preview != null) {
        await widget.manager.publish(preview!);
        if (mounted) Navigator.pop(context);
      } else {
        preview = await widget.manager.preview(
          type,
          address.text,
          ref: type == SourceType.git ? ref.text.trim() : '',
        );
      }
    } catch (e) {
      error = switch (e) {
        StateError(:final message) => message,
        FormatException(:final message) => message,
        _ => 'Cannot save catalog. Check permissions and available space.',
      };
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  List<Widget> form() => [
    if (widget.source == null) ...[
      Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final option in SourceType.values.where((e) => e.external))
            ArcaneSegment(
              option.label,
              selected: option == type,
              onSelect: () => setState(() {
                type = option;
                error = null;
              }),
            ),
        ],
      ),
      const SizedBox(height: 16),
      ArcaneFormItem(
        stacked: true,
        label: switch (type) {
          SourceType.git => 'HTTPS Git URL or local repository',
          SourceType.local => 'Folder containing catalog.yaml',
          _ => 'HTTPS index URL',
        },
        child: ArcaneInput(
          key: const ValueKey('catalog-address'),
          autofocus: true,
          controller: address,
          trailing: type == SourceType.https
              ? null
              : ArcaneIconButton(
                  semanticLabel: 'Select folder',
                  icon: const Icon(LucideIcons.folderOpen),
                  onPressed: () async {
                    final path = await FilePicker.platform.getDirectoryPath();
                    if (mounted && path != null) address.text = path;
                  },
                ),
        ),
      ),
    ] else ...[
      DetailRow(type.label, address.text, mono: true),
      if (widget.source!.updated != null)
        DetailRow(
          'Last successful check',
          '${widget.source!.updated!.toLocal()}',
        ),
    ],
    if (type == SourceType.git)
      ArcaneFormItem(
        stacked: true,
        label: 'Branch or full commit',
        child: ArcaneInput(controller: ref),
      ),
    const SizedBox(height: 8),
    Text(
      'Check the index and review changes before saving. No tools or server packages will be installed.',
      style: Arcane.of(context).textTheme.bodySmall,
    ),
  ];

  List<Widget> review(CatalogPreview change) {
    final s = change.next;
    final oldRef = change.previous?.ref;
    final addresses = change.addresses.toList();
    return [
      DetailRow('Source', '${s.name} · ${s.id}'),
      DetailRow(type.label, s.address, mono: true),
      if (s.ref.isNotEmpty)
        DetailRow(
          'Git ref',
          oldRef != null && oldRef != s.ref ? '$oldRef → ${s.ref}' : s.ref,
          mono: true,
        ),
      if (s.revision != null) DetailRow('Commit', s.revision!, mono: true),
      DetailRow('SHA-256', s.digest!, mono: true),
      const Hairline(height: 22),
      Text(
        '${change.added.length} added  ·  ${change.changed.length} changed  ·  ${change.removed.length} removed',
        style: Arcane.of(context).textTheme.titleMedium,
      ),
      if (addresses.length > 6)
        Disclosure(
          title: const Text('Repositories, downloads and checksums'),
          children: [CopyText(addresses.join('\n\n'), style: Arcane.code)],
        )
      else ...[
        for (final line in addresses) ...[
          const SizedBox(height: 12),
          CopyText(line, style: Arcane.code),
        ],
      ],
      for (final (label, values) in [
        ('Added', change.added),
        ('Changed', change.changed),
        ('Removed', change.removed),
      ])
        if (values.length > 8)
          Disclosure(
            title: Text('$label · ${values.length}'),
            children: [
              CopyText(
                [
                  for (final key in values)
                    '${(s.resources[key] ?? change.before[key])!.name} · $key',
                ].join('\n'),
              ),
            ],
          )
        else if (values.isNotEmpty)
          DetailRow(label, values.join(', ')),
      if (!s.enabled) const Text('This source will remain disabled.'),
      const Notice(
        'Listings are unverified. Saving never authorizes code execution or redirects existing instances. Repository changes pause automatic builds.',
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final change = preview;
    return ReviewPanel(
      width: 680,
      scrollable: true,
      title: Text(
        change != null
            ? 'Review catalog'
            : widget.source == null
            ? 'Add source'
            : 'Refresh source',
      ),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (error != null) Notice(error!, error: true),
          if (!busy)
            ...change == null ? form() : review(change)
          else
            SignalBuilder(
              builder: (context) {
                final queue = widget.manager.queue;
                final task = queue.tasks
                    .where(
                      (t) =>
                          t.instanceId == CatalogManager.taskTarget &&
                          t.active &&
                          t.operation == 'Check catalog',
                    )
                    .firstOrNull;
                return Column(
                  children: [
                    Text(task?.step ?? 'Saving catalog…'),
                    if (task?.cancellable == true)
                      ArcaneButton(
                        onPressed: () => queue.cancel(task!),
                        child: const Text('Cancel check'),
                      ),
                  ],
                );
              },
            ),
        ],
      ),
      actions: [
        if (!busy)
          ArcaneButton(
            onPressed: () => change == null
                ? Navigator.pop(context)
                : setState(() {
                    preview = null;
                    error = null;
                  }),
            child: Text(change == null ? 'Cancel' : 'Back'),
          ),
        ArcaneButton(
          tone: ButtonTone.primary,
          onPressed: busy ? null : advance,
          child: Text(
            busy
                ? 'Working…'
                : change == null
                ? 'Check source'
                : change.previous == null
                ? 'Add & enable'
                : 'Save snapshot',
          ),
        ),
      ],
    );
  }
}

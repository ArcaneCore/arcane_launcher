import 'package:arcane_launcher/model/config_document.dart';
import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/widget/controls.dart';
import 'package:arcane_launcher/widget/input.dart';
import 'package:arcane_launcher/widget/menu.dart';
import 'package:arcane_launcher/widget/page_layout.dart';
import 'package:arcane_launcher/widget/switch.dart';
import 'package:arcane_launcher/widget/tag.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// Form editor for an INI-style server config.
///
/// Entries are grouped by the file's section banners and only the visible
/// rows are built, so editing a large config stays fast.
class ConfigForm extends StatefulWidget {
  const ConfigForm({
    super.key,
    required this.document,
    required this.onSave,
    this.onEdited,
    this.fileName,
    this.path,
  });

  final VoidCallback? onEdited;
  final String? fileName, path;

  final ConfigDocument document;

  /// Persists the document; throws when saving failed.
  final Future<void> Function() onSave;

  @override
  State<ConfigForm> createState() => _ConfigFormState();
}

class _ConfigFormState extends State<ConfigForm> {
  final _search = TextEditingController();
  final _filter = FocusNode();
  final _scroll = ScrollController();
  final _changed = ValueNotifier<int>(0);
  String _query = '';
  ConfigSection? _section;
  final _invalid = <ConfigEntry, String>{};
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _changed.value = widget.document.changedCount;
  }

  @override
  void dispose() {
    _search.dispose();
    _filter.dispose();
    _scroll.dispose();
    _changed.dispose();
    super.dispose();
  }

  List<_ConfigRow> _rows() {
    final query = _query.trim().toLowerCase();
    final rows = <_ConfigRow>[];
    for (final section in widget.document.sections) {
      if (_section != null && section != _section) continue;
      final matches = section.entries.where((entry) {
        if (query.isEmpty) return true;
        return entry.key.toLowerCase().contains(query) ||
            entry.description.toLowerCase().contains(query);
      }).toList();
      if (matches.isEmpty) continue;
      rows.add(_SectionRow(section.title, matches.length));
      rows.addAll(matches.map(_EntryRow.new));
    }
    return rows;
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows();
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyF, control: true):
            _filter.requestFocus,
        const SingleActivator(LogicalKeyboardKey.keyS, control: true): _save,
      },
      child: Focus(
        autofocus: true,
        skipTraversal: true,
        child: LayoutBuilder(
          builder: (context, box) {
            final indexed =
                widget.document.sections.length > 1 &&
                box.maxWidth >= MediaQuery.textScalerOf(context).scale(855);
            // Only shrink for a short file, never while filtering a large one.
            final short = !indexed && widget.document.entries.length <= 8;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _toolbar(context, indexed),
                const Hairline(height: 28),
                Flexible(
                  child: Row(
                    crossAxisAlignment: short
                        ? CrossAxisAlignment.start
                        : CrossAxisAlignment.stretch,
                    children: [
                      if (indexed) ...[
                        SizedBox(
                          width: MediaQuery.textScalerOf(context).scale(214),
                          child: _index(context),
                        ),
                        const Hairline.vertical(width: 40),
                      ],
                      Expanded(
                        key: const ValueKey('entries'),
                        child: AbsorbPointer(
                          absorbing: _saving,
                          child: rows.isEmpty
                              ? const EmptyState(
                                  LucideIcons.searchX,
                                  'No matching settings',
                                )
                              : ListView.builder(
                                  shrinkWrap: short,
                                  controller: _scroll,
                                  itemCount: rows.length,
                                  itemBuilder: (context, index) {
                                    final row = rows[index];
                                    return switch (row) {
                                      _SectionRow() => _SectionHeader(row: row),
                                      _EntryRow() => _ConfigEntryTile(
                                        key: ValueKey(row.entry),
                                        entry: row.entry,
                                        invalid: _invalid,
                                        onChanged: _handleChanged,
                                        onValidityChanged: () =>
                                            setState(() {}),
                                      ),
                                    };
                                  },
                                ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  void _filterRows(VoidCallback change) {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(change);
  }

  Widget _index(BuildContext context) {
    final theme = Arcane.of(context);
    final doc = widget.document;
    final sections = doc.sections.where((s) => s.entries.isNotEmpty).toList();
    return ListView.builder(
      itemCount: sections.length + 1,
      itemBuilder: (context, i) {
        final item = i == 0 ? null : sections[i - 1];
        final label = item?.title ?? 'All settings';
        final selected = item == _section;
        return Pressable(
          selected: selected,
          tooltip: label,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          border: selected
              ? theme.colorScheme.primary.withValues(alpha: .35)
              : null,
          fill: selected
              ? theme.colorScheme.primary.withValues(alpha: .10)
              : null,
          onPressed: () => _filterRows(() => _section = item),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: theme.textTheme.titleSmall.copyWith(
                    color: selected
                        ? theme.colorScheme.primary
                        : theme.colorScheme.onSurface,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '${item?.entries.length ?? doc.entries.length}',
                style: theme.textTheme.bodySmall.copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _toolbar(BuildContext context, bool indexed) {
    final colorScheme = Arcane.of(context).colorScheme;
    final file = widget.fileName;
    final width = MediaQuery.sizeOf(context).width;
    final wide = width >= MediaQuery.textScalerOf(context).scale(960);
    final location = ArcaneHint(
      message: widget.path ?? '',
      child: Row(
        children: [
          Icon(LucideIcons.fileText, size: 17, color: colorScheme.brass),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              file ?? '',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Arcane.of(context).textTheme.titleSmall,
            ),
          ),
        ],
      ),
    );
    return Column(
      children: [
        if (!wide && file != null) ...[location, const SizedBox(height: 10)],
        Row(
          children: [
            if (wide && file != null) ...[
              Expanded(child: location),
              const SizedBox(width: 20),
            ],
            Expanded(
              child: ArcaneInput(
                controller: _search,
                focusNode: _filter,
                icon: LucideIcons.search,
                placeholder: 'Search settings',
                onChanged: (value) => _filterRows(() => _query = value),
              ),
            ),
            if (!indexed && widget.document.sections.length > 1) ...[
              const SizedBox(width: 6),
              ArcaneMenu<ConfigSection>(
                tooltip: _section?.title ?? 'Filter by section',
                selected: _section,
                choices: [
                  for (final section in widget.document.sections)
                    MenuChoice(section, section.title),
                ],
                onSelected: (section) => _filterRows(
                  () => _section = _section == section ? null : section,
                ),
                child: Icon(
                  LucideIcons.listFilter,
                  color: _section == null ? null : colorScheme.primary,
                ),
              ),
            ],
            const SizedBox(width: 8),
            ValueListenableBuilder<int>(
              valueListenable: _changed,
              builder: (context, changed, _) {
                return Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (MediaQuery.sizeOf(context).width >
                        MediaQuery.textScalerOf(context).scale(680))
                      ArcaneTag(
                        label: _invalid.isNotEmpty
                            ? '${_invalid.length} invalid'
                            : changed == 0
                            ? 'No changes'
                            : '$changed changed',
                        color: _invalid.isNotEmpty
                            ? colorScheme.error
                            : changed > 0
                            ? colorScheme.primary
                            : null,
                      ),
                    const SizedBox(width: 10),
                    ArcaneButton(
                      tone: ButtonTone.primary,
                      tooltip: 'Ctrl+S',
                      onPressed: changed == 0 || _saving || _invalid.isNotEmpty
                          ? null
                          : _save,
                      child: Text(_saving ? 'Saving…' : 'Save'),
                    ),
                  ],
                );
              },
            ),
          ],
        ),
        if ((!indexed && _section != null) || _invalid.isNotEmpty)
          Align(
            alignment: Alignment.centerLeft,
            child: Wrap(
              spacing: 12,
              children: [
                if (_section != null && _invalid.isEmpty)
                  ArcaneButton(
                    tone: ButtonTone.quiet,
                    icon: const Icon(LucideIcons.x, size: 14),
                    child: Text(
                      _section!.title,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onPressed: () => _filterRows(() => _section = null),
                  ),
                if (_invalid.isNotEmpty)
                  ArcaneButton(
                    tone: ButtonTone.quiet,
                    onPressed: () => _filterRows(() {
                      _section = null;
                      _query = _invalid.keys.first.key;
                      _search.text = _query;
                    }),
                    icon: Icon(
                      LucideIcons.circleAlert,
                      color: colorScheme.error,
                    ),
                    child: Text(
                      'Fix ${_invalid.keys.first.key}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: colorScheme.error),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  void _handleChanged() {
    _changed.value = widget.document.changedCount;
    widget.onEdited?.call();
  }

  Future<void> _save() async {
    if (_saving || _invalid.isNotEmpty || !widget.document.hasChanges) return;
    setState(() => _saving = true);
    try {
      await widget.onSave();
      widget.document.acceptChanges();
      if (mounted) _handleChanged();
    } catch (_) {
      // The owner of [ConfigForm.onSave] reports the error to the user.
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }
}

sealed class _ConfigRow {
  const _ConfigRow();
}

class _SectionRow extends _ConfigRow {
  const _SectionRow(this.title, this.count);

  final String title;
  final int count;
}

class _EntryRow extends _ConfigRow {
  const _EntryRow(this.entry);

  final ConfigEntry entry;
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.row});

  final _SectionRow row;

  @override
  Widget build(BuildContext context) {
    final theme = Arcane.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 10, 4, 10),
      child: Row(
        children: [
          Flexible(child: Text(row.title, style: theme.textTheme.titleLarge)),
          const SizedBox(width: 10),
          Text('${row.count}', style: theme.textTheme.bodySmall),
        ],
      ),
    );
  }
}

class _ConfigEntryTile extends StatefulWidget {
  const _ConfigEntryTile({
    super.key,
    required this.entry,
    required this.onChanged,
    required this.invalid,
    required this.onValidityChanged,
  });

  final ConfigEntry entry;
  final VoidCallback onChanged;
  final VoidCallback onValidityChanged;
  final Map<ConfigEntry, String> invalid;

  @override
  State<_ConfigEntryTile> createState() => _ConfigEntryTileState();
}

class _ConfigEntryTileState extends State<_ConfigEntryTile> {
  TextEditingController? _controller;

  @override
  void initState() {
    super.initState();
    if (widget.entry.type != ConfigValueType.boolean) {
      _controller = TextEditingController(
        text: widget.invalid[widget.entry] ?? widget.entry.displayValue,
      );
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    final colorScheme = Arcane.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: colorScheme.outlineVariant)),
      ),
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 5),
      child: LayoutBuilder(
        builder: (context, box) {
          final label = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                entry.key,
                style: Arcane.of(context).textTheme.titleSmall.copyWith(
                  color: entry.isModified ? colorScheme.primary : null,
                ),
              ),
              if (entry.description.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: Arcane.space2),
                  child: ArcaneHint(
                    message: entry.description,
                    child: Text(
                      entry.description,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
            ],
          );
          if (box.maxWidth < MediaQuery.textScalerOf(context).scale(520)) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [label, const SizedBox(height: 6), _control(entry)],
            );
          }
          return Row(
            children: [
              SizedBox(
                width: (box.maxWidth * .46).clamp(220, 370),
                child: label,
              ),
              const SizedBox(width: 24),
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: entry.type == ConfigValueType.string
                          ? double.infinity
                          : 220,
                    ),
                    child: _control(entry),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _control(ConfigEntry entry) {
    switch (entry.type) {
      case ConfigValueType.boolean:
        return Align(
          alignment: Alignment.centerLeft,
          child: ArcaneSwitch(
            value: entry.boolValue,
            onChanged: (value) {
              setState(() => entry.boolValue = value);
              widget.onChanged();
            },
          ),
        );
      case ConfigValueType.integer:
      case ConfigValueType.decimal:
      case ConfigValueType.string:
        return Semantics(
          label: entry.key,
          child: ArcaneInput(
            controller: _controller,
            onChanged: _handleText,
            errorText: widget.invalid.containsKey(entry)
                ? entry.type == ConfigValueType.integer
                      ? 'Enter a whole number'
                      : 'Enter a number'
                : null,
          ),
        );
    }
  }

  void _handleText(String text) {
    final entry = widget.entry;
    final value = text.trim();
    final valid = switch (entry.type) {
      ConfigValueType.boolean => true,
      ConfigValueType.integer => int.tryParse(value) != null,
      ConfigValueType.decimal => double.tryParse(value) != null,
      ConfigValueType.string => true,
    };
    final wasInvalid = widget.invalid.containsKey(entry);
    if (!valid) {
      widget.invalid[entry] = text;
      if (!wasInvalid) widget.onValidityChanged();
      return;
    }
    widget.invalid.remove(entry);
    final modified = entry.isModified;
    entry.updateDisplayValue(value);
    if (wasInvalid) widget.onValidityChanged();
    if (modified != entry.isModified) setState(() {});
    widget.onChanged();
  }
}

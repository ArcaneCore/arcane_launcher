import 'package:arcane_launcher/feature/config/fields.dart';
import 'package:arcane_launcher/feature/config/review.dart';
import 'package:arcane_launcher/model/config_document.dart';
import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/widget/controls.dart';
import 'package:arcane_launcher/widget/dialog/panel.dart';
import 'package:arcane_launcher/widget/input.dart';
import 'package:arcane_launcher/widget/menu.dart';
import 'package:arcane_launcher/widget/page_layout.dart';
import 'package:arcane_launcher/widget/switch.dart';
import 'package:arcane_launcher/widget/tag.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

class ConfigForm extends StatefulWidget {
  const ConfigForm({
    super.key,
    required this.document,
    required this.onSave,
    this.fields,
    this.template,
    this.warning,
    this.onDefault,
    this.onReview,
    this.onEdited,
    this.onTemplates,
    this.onReload,
    this.fileName,
    this.path,
  });

  final VoidCallback? onEdited, onTemplates, onReload, onDefault;
  final String? fileName, path, warning;
  final ConfigDocument document;
  final ConfigDocument? template;
  final ConfigFields? fields;
  final Future<bool> Function()? onReview;
  final Future<void> Function() onSave;

  @override
  State<ConfigForm> createState() => _ConfigFormState();
}

enum _View {
  basic('Basic'),
  full('Full'),
  source('Source');

  const _View(this.label);
  final String label;
}

class _ConfigFormState extends State<ConfigForm> {
  final _search = TextEditingController();
  final _scroll = ScrollController();
  final _raw = TextEditingController();
  final _sourceFocus = FocusNode();
  late final _fields = widget.fields ?? ConfigFields();
  ConfigDocument get doc => widget.document;
  String _language = 'en_US';
  String _query = '';
  ConfigSection? _section;
  _View _view = _View.full;
  bool _saving = false;
  final _invalid = <ConfigEntry, String>{};

  @override
  void initState() {
    super.initState();
    _validate();
  }

  @override
  void dispose() {
    _search.dispose();
    _scroll.dispose();
    _raw.dispose();
    _sourceFocus.dispose();
    super.dispose();
  }

  void _validate() {
    _invalid.clear();
    for (final e in doc.entries) {
      if (!e.isModified) continue;
      final problem = _fields[e.key].validate(e.displayValue);
      if (problem != null) _invalid[e] = problem;
    }
  }

  void _edited() {
    _validate();
    widget.onEdited?.call();
    setState(() {});
  }

  Future<void> _select(_View next, {int? line}) async {
    if (_view == next && line == null) return;
    if (next == _View.source) {
      if (_view != next) {
        final allow = await showPanel<bool>(
          context: context,
          builder: (ctx) => ReviewPanel(
            title: const Text('Show source?'),
            scrollable: true,
            content: const Text(
              'Source shows passwords, database connections and tokens in plain text. Check who can see your screen.',
            ),
            actions: [
              ArcaneButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              ArcaneButton(
                tone: ButtonTone.primary,
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Show source'),
              ),
            ],
          ),
        );
        if (!mounted || allow != true) return;
        _raw.text = doc.source;
      }
      if (line != null) {
        final lines = RegExp(r'\r\n|\r|\n').allMatches(_raw.text);
        final start = line <= 1 ? 0 : lines.elementAt(line - 2).end;
        final end = lines.skip(line - 1).firstOrNull?.start ?? _raw.text.length;
        _raw.selection = TextSelection(baseOffset: start, extentOffset: end);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _sourceFocus.requestFocus();
        });
      }
    }
    _filterRows(() {
      _view = next;
      _section = null;
      _search.clear();
      _query = '';
    });
  }

  List<_ConfigRow> _rows() {
    final query = _query.trim().toLowerCase();
    final rows = <_ConfigRow>[];
    for (final section in doc.sections) {
      if (_section != null && section != _section) continue;
      final matches = section.entries.where((e) {
        final field = _fields[e.key];
        if (_view == _View.basic &&
            (!field.basic ||
                doc.unique(e.key) == null ||
                field.description(e, _language).isEmpty)) {
          return false;
        }
        return field.matches(e, query);
      }).toList();
      if (matches.isEmpty) continue;
      rows.add(_SectionRow(section.title, matches.length));
      rows.addAll(matches.map(_EntryRow.new));
    }
    return rows;
  }

  @override
  Widget build(BuildContext context) {
    return AbsorbPointer(
      absorbing: _saving,
      child: LayoutBuilder(
        builder: (context, box) {
          final scale = MediaQuery.textScalerOf(context);
          final indexed =
              _view == _View.full &&
              doc.sections.where((s) => s.entries.isNotEmpty).length > 1 &&
              box.maxWidth >= scale.scale(855);
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _toolbar(context, indexed, box.maxWidth, box.maxHeight),
              const Hairline(height: 16),
              Flexible(
                fit: _view == _View.source ? FlexFit.tight : FlexFit.loose,
                child: _view == _View.source
                    ? _source(context)
                    : _entries(indexed),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _source(BuildContext context) {
    final theme = Arcane.of(context);
    final cs = theme.colorScheme;
    return CupertinoTextField(
      key: const ValueKey('config-source'),
      focusNode: _sourceFocus,
      controller: _raw,
      minLines: null,
      maxLines: null,
      expands: true,
      textAlignVertical: TextAlignVertical.top,
      decoration: BoxDecoration(
        color: cs.field,
        borderRadius: Arcane.controlRadius,
        border: Border.all(color: cs.outlineVariant),
      ),
      style: theme.textTheme.bodyMedium.copyWith(
        fontFamily: 'Consolas',
        height: 1.5,
      ),
      cursorColor: cs.primary,
      padding: const EdgeInsets.all(14),
      autocorrect: false,
      enableSuggestions: false,
      onChanged: (text) {
        doc.replaceSource(text);
        _edited();
      },
    );
  }

  Widget _entries(bool indexed) {
    final rows = _rows();
    final short = !indexed && doc.entries.length <= 8;
    return Row(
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
          child: rows.isEmpty
              ? SingleChildScrollView(
                  child: EmptyState(
                    LucideIcons.searchX,
                    _view == _View.basic
                        ? 'No matching common fields. Open Full to see every key.'
                        : 'No matching settings',
                  ),
                )
              : CupertinoScrollbar(
                  controller: _scroll,
                  child: ListView.builder(
                    shrinkWrap: short,
                    controller: _scroll,
                    padding: const EdgeInsets.only(bottom: 12),
                    itemCount: rows.length,
                    itemBuilder: (context, index) {
                      final row = rows[index];
                      if (row is _SectionRow) return _SectionHeader(row: row);
                      final e = (row as _EntryRow).entry;
                      return _ConfigEntryTile(
                        key: ValueKey(e),
                        entry: e,
                        field: _fields[e.key],
                        language: _language,
                        basic: _view == _View.basic,
                        duplicate: doc.unique(e.key) == null,
                        template: widget.template,
                        invalid: _invalid[e],
                        onChanged: _edited,
                        onDefault: widget.onDefault,
                        onLocate: () => _select(_View.source, line: e.number),
                      );
                    },
                  ),
                ),
        ),
      ],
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
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          border: selected
              ? theme.colorScheme.primary.withValues(alpha: .42)
              : null,
          fill: selected
              ? Color.alphaBlend(
                  theme.colorScheme.primary.withValues(alpha: .07),
                  theme.colorScheme.surfaceContainerHigh,
                )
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

  Widget _toolbar(
    BuildContext context,
    bool indexed,
    double width,
    double height,
  ) {
    final theme = Arcane.of(context);
    final cs = theme.colorScheme;
    final scale = MediaQuery.textScalerOf(context);
    final wide = width >= scale.scale(700);
    final compact = width < scale.scale(455);
    final changed = doc.changedCount;
    final raw = _view == _View.source;
    final errors = doc.problems;
    final issue = errors.isNotEmpty
        ? 'L${errors.keys.first} · ${errors.values.first}'
        : _invalid.isNotEmpty
        ? 'Fix ${_invalid.keys.first.key}'
        : null;
    final tabs = [
      for (final view in _View.values)
        ArcaneSegment(
          view.label,
          selected: _view == view,
          onSelect: () => _select(view),
        ),
    ];
    final file = Text(
      widget.fileName ?? '',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: theme.textTheme.titleSmall,
    );
    final title = widget.warning ?? (raw ? 'Plain text · private' : null);
    final views = compact
        ? ArcaneMenu<_View>(
            selected: _view,
            choices: [
              for (final view in _View.values) MenuChoice(view, view.label),
            ],
            onSelected: _select,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(_view.label),
                const Icon(LucideIcons.chevronDown, size: 15),
              ],
            ),
          )
        : Row(mainAxisSize: MainAxisSize.min, children: tabs);
    return Column(
      children: [
        Row(
          children: [
            views,
            const SizedBox(width: 8),
            if (wide) ...[
              Expanded(child: file),
              if (title != null)
                Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: ArcaneTag(label: title, color: cs.error),
                ),
            ] else
              const Spacer(),
            if (!raw)
              ArcaneButton(
                tone: ButtonTone.quiet,
                onPressed: () => setState(
                  () => _language = _language == 'en_US' ? 'zh_CN' : 'en_US',
                ),
                child: Text(_language == 'en_US' ? '中文' : 'English'),
              ),
            if (widget.onTemplates != null)
              if (wide)
                ArcaneButton(
                  tone: ButtonTone.quiet,
                  onPressed: widget.onTemplates,
                  child: const Text('Templates'),
                )
              else
                ArcaneIconButton(
                  semanticLabel: 'Templates',
                  icon: const Icon(LucideIcons.files),
                  onPressed: widget.onTemplates,
                ),
            if (widget.onReload != null)
              ArcaneIconButton(
                semanticLabel: changed == 0 ? 'Reload' : 'Review draft or reload',
                icon: const Icon(LucideIcons.refreshCw),
                onPressed: widget.onReload,
              ),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            if (raw)
              Expanded(
                child: Text(
                  'Syntax issues · ${errors.length}    Duplicate keys · ${doc.duplicates.length}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall,
                ),
              )
            else
              Expanded(
                child: ArcaneInput(
                  controller: _search,
                  icon: LucideIcons.search,
                  placeholder: 'Search settings',
                  onChanged: (v) => _filterRows(() => _query = v),
                ),
              ),
            if (!indexed && _view == _View.full && doc.sections.length > 1)
              ArcaneMenu<ConfigSection?>(
                semanticLabel: _section?.title ?? 'Filter by section',
                selected: _section,
                choices: [
                  const MenuChoice<ConfigSection?>(null, 'All settings'),
                  for (final section in doc.sections)
                    if (section.entries.isNotEmpty)
                      MenuChoice<ConfigSection?>(section, section.title),
                ],
                onSelected: (section) => _filterRows(
                  () => _section = _section == section ? null : section,
                ),
                child: Icon(
                  LucideIcons.listFilter,
                  color: _section == null ? null : cs.primary,
                ),
              ),
            const SizedBox(width: 8),
            if (!compact || changed > 0)
              if (issue == null && changed == 0)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Text('No changes', style: theme.textTheme.labelMedium),
                )
              else
                ArcaneTag(
                  label: issue != null
                      ? compact
                            ? '!'
                            : '$changed changed · invalid'
                      : compact
                      ? '+$changed'
                      : '$changed changed',
                  color: issue != null ? cs.error : cs.primary,
                ),
            const SizedBox(width: 8),
            ArcaneButton(
              tone: ButtonTone.primary,
              onPressed: changed == 0 || _saving || issue != null
                  ? null
                  : _save,
              child: Text(_saving ? 'Saving…' : 'Save'),
            ),
          ],
        ),
        if (issue != null ||
            (!indexed && _section != null) ||
            (!wide && widget.fileName != null && height > scale.scale(220)))
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              children: [
                if (issue != null)
                  Flexible(
                    child: ArcaneButton(
                      tone: ButtonTone.quiet,
                      flush: true,
                      onPressed: () {
                        if (errors.isNotEmpty || raw) {
                          _select(
                            _View.source,
                            line: errors.isNotEmpty
                                ? errors.keys.first
                                : _invalid.keys.first.number,
                          );
                        } else {
                          _filterRows(() {
                            _view = _View.full;
                            _section = null;
                            _query = _invalid.keys.first.key;
                            _search.text = _query;
                          });
                        }
                      },
                      child: Text(
                        issue,
                        style: TextStyle(color: cs.error),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  )
                else if (!indexed && _section != null)
                  Flexible(
                    child: ArcaneButton(
                      tone: ButtonTone.quiet,
                      flush: true,
                      onPressed: () => _filterRows(() => _section = null),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              _section!.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 5),
                          Icon(LucideIcons.x, size: 13, color: cs.primary),
                        ],
                      ),
                    ),
                  )
                else
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 2, bottom: 2),
                      child: file,
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Future<void> _save() async {
    if (_saving ||
        _invalid.isNotEmpty ||
        doc.problems.isNotEmpty ||
        !doc.hasChanges) {
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() => _saving = true);
    try {
      validateEdits(doc, _fields);
      if (widget.onReview != null && !await widget.onReview!()) return;
      if (!mounted) return;
      await widget.onSave();
      if (doc.hasChanges) doc.acceptChanges();
      if (mounted) _edited();
    } on StateError catch (e) {
      if (mounted && e.message.isNotEmpty) {
        showFeedback(context, e.message, error: true);
      }
    } catch (_) {
      if (mounted) {
        showFeedback(
          context,
          'Save failed. Check access and available space. Draft retained.',
          error: true,
        );
      }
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
    required this.field,
    required this.language,
    required this.basic,
    required this.duplicate,
    required this.template,
    required this.invalid,
    required this.onChanged,
    required this.onDefault,
    required this.onLocate,
  });
  final ConfigEntry entry;
  final ConfigField field;
  final String language;
  final bool basic, duplicate;
  final ConfigDocument? template;
  final String? invalid;
  final VoidCallback onChanged, onLocate;
  final VoidCallback? onDefault;
  @override
  State<_ConfigEntryTile> createState() => _ConfigEntryTileState();
}

class _ConfigEntryTileState extends State<_ConfigEntryTile> {
  ConfigEntry get entry => widget.entry;
  String get _initial =>
      sensitive(entry.key, entry.value) ? '' : entry.displayValue;
  late final _controller = TextEditingController(text: _initial);
  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Arcane.of(context);
    final cs = theme.colorScheme;
    final field = widget.field;
    final name = field.name(widget.language);
    final description = field.description(entry, widget.language);
    final paired = widget.template?.unique(entry.key);
    final meta = [
      if (widget.duplicate) 'Duplicate · resolve in Source',
      if (widget.template != null && paired == null) 'Outside template',
      if (!widget.basic) ...[
        field.type ??
            'Inferred ${entry.type == ConfigValueType.boolean ? "0/1" : entry.type.name}',
        field.source,
        if (field.data['category'] != null) field.data['category'],
      ],
      if (field.constraints.isNotEmpty) field.constraints,
      if (field.data.containsKey('default') &&
          paired == null &&
          !sensitive(entry.key, '${field.data["default"]}'))
        'Suggested · ${field.data["default"]}',
    ].join(' · ');
    final title = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              entry.key,
              style: theme.textTheme.titleSmall.copyWith(
                color: entry.isModified ? cs.primary : null,
              ),
            ),
            if (name.isNotEmpty && name != entry.key)
              Text(name, style: theme.textTheme.bodyMedium),
          ],
        ),
        if (description.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Text(
              description,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall,
            ),
          ),
        if (meta.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              meta,
              style: theme.textTheme.labelMedium.copyWith(
                fontWeight: FontWeight.w400,
                color: widget.duplicate
                    ? cs.error
                    : cs.onSurfaceVariant.withValues(alpha: .76),
              ),
            ),
          ),
      ],
    );
    final hidden = sensitive(entry.key, entry.value);
    final choices = field.data['values'] as List?;
    final boolean =
        !hidden &&
        field.type == 'boolean' &&
        field.validate(entry.displayValue) == null;
    final input = Row(
      children: [
        Expanded(
          child: widget.duplicate
              ? Text(
                  safeValue(entry),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                )
              : boolean
              ? Align(
                  alignment: Alignment.centerLeft,
                  child: ArcaneSwitch(
                    value: entry.boolValue,
                    onChanged: (v) {
                      entry.boolValue = v;
                      _controller.text = entry.displayValue;
                      widget.onChanged();
                    },
                  ),
                )
              : Semantics(
                  label: entry.key,
                  child: ArcaneInput(
                    obscureText: hidden,
                    placeholder: hidden && entry.displayValue.isNotEmpty
                        ? '••••••••'
                        : null,
                    controller: _controller,
                    trailing: choices == null || hidden
                        ? null
                        : ArcaneMenu<String>(
                            semanticLabel: 'Choose a value',
                            alignEnd: true,
                            selected: entry.displayValue,
                            choices: [
                              for (final choice in choices)
                                MenuChoice('$choice', '$choice'),
                            ],
                            onSelected: (value) {
                              _controller.text = value;
                              entry.updateDisplayValue(value);
                              widget.onChanged();
                            },
                            child: const Icon(
                              LucideIcons.chevronDown,
                              size: 16,
                            ),
                          ),
                    errorText: widget.invalid,
                    onChanged: (value) {
                      entry.updateDisplayValue(value);
                      widget.onChanged();
                    },
                  ),
                ),
        ),
        if (paired != null && !widget.duplicate)
          ArcaneIconButton(
            semanticLabel: 'Restore from .conf.dist · ${safeValue(paired)}',
            icon: const Icon(LucideIcons.undo2),
            onPressed: paired.value == entry.value
                ? null
                : () {
                    entry.restore(paired);
                    _controller.text = _initial;
                    widget.onDefault?.call();
                    widget.onChanged();
                  },
          ),
        if (!widget.basic)
          ArcaneButton(
            tone: ButtonTone.quiet,
            onPressed: widget.onLocate,
            child: Text('L${entry.number}', style: theme.textTheme.bodySmall),
          ),
      ],
    );
    return Container(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: cs.outlineVariant)),
      ),
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 5),
      child: LayoutBuilder(
        builder: (context, box) {
          if (box.maxWidth < MediaQuery.textScalerOf(context).scale(520)) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [title, const SizedBox(height: 6), input],
            );
          }
          return Row(
            children: [
              SizedBox(width: box.maxWidth * .53, child: title),
              const SizedBox(width: 22),
              Expanded(child: input),
            ],
          );
        },
      ),
    );
  }
}

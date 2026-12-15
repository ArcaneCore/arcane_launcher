import 'package:arcane_launcher/page/launcher/launcher.dart';
import 'package:arcane_launcher/theme/arcane_theme.dart';
import 'package:arcane_launcher/view_model/setting_view_model.dart';
import 'package:arcane_launcher/widget/controls.dart';
import 'package:arcane_launcher/widget/page_layout.dart';
import 'package:arcane_launcher/widget/run_action.dart';
import 'package:flutter/services.dart';
import 'package:get_it/get_it.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// A separate, opaque route replaces the shell. Only the body scrolls.
class WizardLayout extends StatelessWidget {
  const WizardLayout({
    super.key,
    required this.title,
    required this.steps,
    required this.index,
    required this.content,
    required this.next,
    required this.action,
    this.back,
    this.error,
    this.busy = false,
  });
  final String title, action;
  final String? error;
  final List<String> steps;
  final int index;
  final Widget content;
  final VoidCallback? back, next;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final theme = Arcane.of(context);
    final scale = MediaQuery.textScalerOf(context).scale(1);
    final size = MediaQuery.sizeOf(context);
    final wide = size.width > 1000 * scale && size.height > 570 * scale;
    final short = size.height < 570 * scale;
    final inset = Arcane.sceneInset(size.width);
    final dark = theme.colorScheme.dark;
    void close() => Navigator.pop(context, false);
    final top = Padding(
      padding: EdgeInsets.symmetric(
        horizontal: short ? 12 : 28,
        vertical: short ? 4 : 14,
      ),
      child: Row(
        children: [
          const CustomPaint(
            size: Size.square(28),
            painter: ArcaneMark(Arcane.gold),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Arcane',
              style: theme.textTheme.headlineSmall.copyWith(
                fontSize: 22,
                color: Arcane.imageInk,
                letterSpacing: -.8,
              ),
            ),
          ),
          ArcaneIconButton(
            tooltip: dark ? 'Light mode' : 'Dark mode',
            ink: Arcane.imageInk,
            icon: Icon(dark ? LucideIcons.sun : LucideIcons.moon),
            onPressed: () => runAction(
              context,
              GetIt.instance<SettingViewModel>().toggleBrightness,
            ),
          ),
          const SizedBox(width: 14),
          Pressable(
            onPressed: close,
            tooltip: 'Close wizard  ·  Esc',
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (size.width > 520 * scale) ...[
                  Text(
                    busy ? 'Run in background' : 'Close',
                    style: const TextStyle(color: Arcane.imageInk),
                  ),
                  const SizedBox(width: 12),
                ],
                const Icon(LucideIcons.x, size: 18, color: Arcane.imageInk),
              ],
            ),
          ),
        ],
      ),
    );
    final progress = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: Arcane.display(
            wide
                ? 48
                : short
                ? 24
                : 36,
          ),
          maxLines: wide ? 3 : 1,
          overflow: TextOverflow.ellipsis,
        ),
        if (wide && steps.isNotEmpty) ...[
          const SizedBox(height: 36),
          for (final (i, label) in steps.indexed)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Row(
                children: [
                  SizedBox(
                    width: 36,
                    child: i < index
                        ? const Align(
                            alignment: Alignment.centerLeft,
                            child: Icon(
                              LucideIcons.check,
                              size: 17,
                              color: Arcane.gold,
                            ),
                          )
                        : Text(
                            '0${i + 1}',
                            style: Arcane.code.copyWith(
                              color: i == index
                                  ? Arcane.gold
                                  : const Color(0xffa6b7cb),
                            ),
                          ),
                  ),
                  Expanded(
                    child: Text(
                      label,
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 16,
                        color: i == index ? Arcane.gold : Arcane.imageInk,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ],
    );
    final panel = Container(
      constraints: BoxConstraints(maxWidth: wide ? 710 : 800),
      clipBehavior: Clip.antiAlias,
      decoration: theme.colorScheme.plate(),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (steps.isNotEmpty)
            Padding(
              padding: EdgeInsets.fromLTRB(
                22,
                short ? 9 : 19,
                18,
                short ? 7 : 15,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      steps[index],
                      style: theme.textTheme.titleLarge,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  Text(
                    '${index + 1} / ${steps.length}',
                    style: Arcane.code.copyWith(color: theme.colorScheme.brass),
                  ),
                ],
              ),
            ),
          if (steps.isNotEmpty) const Hairline(),
          Flexible(
            child: CupertinoScrollbar(
              child: SingleChildScrollView(
                key: ValueKey((index, error)),
                padding: EdgeInsets.all(short ? 12 : 22),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (error != null) Notice(error!, error: true),
                    content,
                  ],
                ),
              ),
            ),
          ),
          if (action.isNotEmpty || back != null) ...[
            const Hairline(),
            Padding(
              padding: EdgeInsets.symmetric(
                horizontal: short ? 10 : 20,
                vertical: short ? 7 : 15,
              ),
              child: Row(
                children: [
                  if (back != null)
                    ArcaneButton(
                      tone: ButtonTone.quiet,
                      onPressed: back,
                      icon: const Icon(LucideIcons.chevronLeft, size: 16),
                      child: const Text('Back'),
                    ),
                  if (back != null) const SizedBox(width: 10),
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: ArcaneButton(
                        onPressed: next,
                        tone: ButtonTone.primary,
                        child: Text(action),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): close},
      child: Focus(
        autofocus: true,
        skipTraversal: true,
        child: Stack(
          fit: StackFit.expand,
          children: [
            const RepaintBoundary(child: LaunchArtwork(reading: true)),
            Column(
              children: [
                top,
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      inset,
                      short ? 0 : 14,
                      inset,
                      short ? 10 : 38,
                    ),
                    child: Align(
                      alignment: const Alignment(-1, -.15),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1240),
                        child: wide
                            ? Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(
                                    flex: 4,
                                    child: Padding(
                                      padding: const EdgeInsets.only(
                                        top: 24,
                                        right: 24,
                                      ),
                                      child: progress,
                                    ),
                                  ),
                                  Expanded(
                                    flex: 7,
                                    child: Align(
                                      alignment: Alignment.topLeft,
                                      heightFactor: 1,
                                      child: panel,
                                    ),
                                  ),
                                ],
                              )
                            : Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (!short || steps.isEmpty) ...[
                                    progress,
                                    SizedBox(height: short ? 8 : 20),
                                  ],
                                  Flexible(child: panel),
                                ],
                              ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

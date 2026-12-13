import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';

export 'package:cupertino_ui/cupertino_ui.dart';

class ArcanePalette {
  ArcanePalette(Color seed, this.dark) : primary = _accent(seed, dark);

  final bool dark;
  Brightness get brightness => dark ? Brightness.dark : Brightness.light;
  final Color primary;
  Color get onPrimary => dark ? black : white;
  Color get surface => Color(dark ? 0xff1b2431 : 0xffffffff);
  Color get surfaceContainerLowest => Color(dark ? 0xff0e141e : 0xfff6f6f5);
  Color get surfaceContainerLow => Color(dark ? 0xff141c28 : 0xfffbfbfa);
  Color get surfaceContainerHigh => Color(dark ? 0xff252f40 : 0xffeaebec);
  Color get surfaceContainerHighest => Color(dark ? 0xff323e50 : 0xffdfe2e5);
  Color get onSurface => Color(dark ? 0xfff5f6fa : 0xff171a21);
  Color get onSurfaceVariant => Color(dark ? 0xffacb9cb : 0xff565d65);
  Color get outline => Color(dark ? 0xff8d97a8 : 0xff687286);
  Color get outlineVariant => Color(dark ? 0xff2b3544 : 0xffe2e3e4);
  Color get error => Color(dark ? 0xffff9591 : 0xffb0242a);
  Color get onError => dark ? black : white;
  Color get errorContainer =>
      Color.alphaBlend(error.withValues(alpha: .10), surface);
  Color get onErrorContainer => error;

  static const black = Color(0xff000000);
  static const white = Color(0xffffffff);
  static const transparent = Color(0x00000000);

  // Preserve the RGB accents saved in older portable profiles. Adjust only
  // their presentation, aiming for contrast on both raised and inset surfaces.
  static Color _accent(Color seed, bool dark) {
    final opaque = seed.withValues(alpha: 1);
    for (var i = 0; i < 20; i++) {
      final color = Color.lerp(opaque, dark ? white : black, i / 20)!;
      final luminance = color.computeLuminance();
      if (dark ? luminance >= .33 : luminance <= .125) return color;
    }
    return dark ? white : black;
  }

  static const accents = [
    Color(0xfff44336),
    Color(0xffe91e63),
    Color(0xff9c27b0),
    Color(0xff673ab7),
    Color(0xff3f51b5),
    Color(0xff2196f3),
    Color(0xff03a9f4),
    Color(0xff00bcd4),
    Color(0xff009688),
    Color(0xff4caf50),
    Color(0xff8bc34a),
    Color(0xffcddc39),
    Color(0xffffeb3b),
    Color(0xffffc107),
    Color(0xffff9800),
    Color(0xffff5722),
    Color(0xff795548),
    Color(0xff607d8b),
  ];
}

class DesktopTheme {
  DesktopTheme(this.colorScheme);
  final ArcanePalette colorScheme;
  Brightness get brightness => colorScheme.brightness;
  late final textTheme = (
    headlineMedium: _style(28, FontWeight.w700, tracking: -.6),
    headlineSmall: _style(24, FontWeight.w700, tracking: -.4),
    titleLarge: _style(18, FontWeight.w600, tracking: -.2),
    titleMedium: _style(16, FontWeight.w600),
    titleSmall: _style(14, FontWeight.w600),
    bodyMedium: _style(14, FontWeight.w400),
    bodySmall: _style(13, FontWeight.w400, muted: true),
    labelLarge: _style(13, FontWeight.w600),
    labelMedium: _style(12, FontWeight.w600, muted: true),
  );

  TextStyle _style(
    double size,
    FontWeight weight, {
    bool muted = false,
    double tracking = 0,
  }) => TextStyle(
    fontFamily: 'Segoe UI',
    fontFamilyFallback: const ['Microsoft YaHei UI', 'PingFang SC'],
    fontSize: size,
    height: size >= 18 ? 1.2 : 1.4,
    letterSpacing: tracking,
    fontWeight: weight,
    color: muted ? colorScheme.onSurfaceVariant : colorScheme.onSurface,
  );
}

class _Scope extends InheritedWidget {
  const _Scope({required this.theme, required super.child});
  final DesktopTheme theme;
  @override
  bool updateShouldNotify(_Scope oldWidget) => oldWidget.theme != theme;
}

class DesktopApp extends StatelessWidget {
  const DesktopApp({
    super.key,
    required this.home,
    this.theme,
    this.title = '',
  });
  final Widget home;
  final DesktopTheme? theme;
  final String title;
  @override
  Widget build(BuildContext context) {
    final data = theme ?? Arcane.theme(const Color(0xff4877ed), dark: true);
    final cs = data.colorScheme;
    return CupertinoApp(
      title: title,
      debugShowCheckedModeBanner: false,
      theme: CupertinoThemeData(
        brightness: data.brightness,
        primaryColor: cs.primary,
        scaffoldBackgroundColor: cs.surfaceContainerLowest,
      ),
      builder: (context, child) => _Scope(
        theme: data,
        child: IconTheme(
          data: IconThemeData(color: cs.onSurfaceVariant, size: 18),
          child: DefaultTextStyle(
            style: data.textTheme.bodyMedium,
            child: _FeedbackHost(
              child: ColoredBox(
                color: cs.surfaceContainerLowest,
                child: child!,
              ),
            ),
          ),
        ),
      ),
      home: home,
    );
  }
}

/// Desktop type, surfaces and interaction states shared across the launcher.
abstract final class Arcane {
  static const radiusControl = 7.0;
  static const radiusCard = 12.0;
  static const radiusTag = 5.0;
  static const space2 = 2.0;
  static const space4 = 4.0;
  static const space8 = 8.0;
  static const space12 = 12.0;
  static const space16 = 16.0;
  static const space24 = 24.0;
  static const panelRadius = BorderRadius.all(Radius.circular(radiusCard));
  static const controlRadius = BorderRadius.all(Radius.circular(radiusControl));
  static const gold = Color(0xffffd590);
  static const onGold = Color(0xff21190f);
  static const dusk = Color(0xff070f1d);
  static const imageInk = Color(0xfff5f5ef);
  static const code = TextStyle(
    fontFamily: 'Consolas',
    fontFamilyFallback: ['Microsoft YaHei UI', 'monospace'],
    fontSize: 13,
    height: 1.6,
    letterSpacing: 0,
  );
  static TextStyle display(double size) => TextStyle(
    fontSize: size,
    fontFamily: 'Georgia',
    fontFamilyFallback: const ['Microsoft YaHei UI', 'serif'],
    fontWeight: FontWeight.w400,
    height: 1.15,
    letterSpacing: -size * .035,
    color: ArcanePalette.white,
  );
  static Color stroke(ArcanePalette cs) =>
      Color.lerp(cs.outlineVariant, cs.onSurfaceVariant, .20)!;
  static double gutter(double width) => width < 600
      ? 16
      : width < 960
      ? 24
      : 32;
  static Color positive(ArcanePalette cs) => cs.brightness == Brightness.dark
      ? const Color(0xff68dcb0)
      : const Color(0xff006c4b);
  static Color caution(ArcanePalette cs) => cs.brightness == Brightness.dark
      ? const Color(0xffffca82)
      : const Color(0xff8d5000);
  static List<BoxShadow> shadow(ArcanePalette cs) => [
    BoxShadow(
      blurRadius: 24,
      offset: const Offset(0, 8),
      color: ArcanePalette.black.withValues(alpha: .16),
    ),
  ];

  static DesktopTheme theme(Color accent, {required bool dark}) =>
      DesktopTheme(ArcanePalette(accent, dark));
  static DesktopTheme of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_Scope>()!.theme;
}

class Hairline extends StatelessWidget {
  const Hairline({
    super.key,
    this.height = 1,
    this.indent = 0,
    this.endIndent = 0,
  }) : width = null;
  const Hairline.vertical({super.key, this.width = 1})
    : height = 1,
      indent = 0,
      endIndent = 0;
  final double? width;
  final double height, indent, endIndent;
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(left: indent, right: endIndent),
    child: SizedBox(
      width: width,
      height: width == null ? height : null,
      child: Center(
        child: Container(
          width: width != null ? 1 : null,
          height: width == null ? 1 : null,
          color: Arcane.of(context).colorScheme.outlineVariant,
        ),
      ),
    ),
  );
}

class ArcaneHint extends StatelessWidget {
  const ArcaneHint({super.key, required this.message, required this.child});
  final String message;
  final Widget child;
  @override
  Widget build(BuildContext context) {
    if (message.isEmpty) return child;
    final theme = Arcane.of(context);
    return RawTooltip(
      hoverDelay: const Duration(milliseconds: 420),
      ignorePointer: true,
      semanticsTooltip: message,
      tooltipBuilder: (context, animation) => FadeTransition(
        opacity: animation,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
          constraints: const BoxConstraints(maxWidth: 380),
          decoration: BoxDecoration(
            color: theme.colorScheme.onSurface,
            borderRadius: Arcane.controlRadius,
          ),
          child: Text(
            message,
            style: theme.textTheme.bodySmall.copyWith(
              color: theme.colorScheme.surface,
            ),
          ),
        ),
      ),
      child: child,
    );
  }
}

class CopyRegion extends StatelessWidget {
  const CopyRegion({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => SelectableRegion(
    selectionControls: cupertinoDesktopTextSelectionHandleControls,
    contextMenuBuilder: (context, region) =>
        CupertinoAdaptiveTextSelectionToolbar.buttonItems(
          anchors: region.contextMenuAnchors,
          buttonItems: region.contextMenuButtonItems,
        ),
    child: child,
  );
}

class CopyText extends StatelessWidget {
  const CopyText(this.text, {super.key, this.style});
  final String text;
  final TextStyle? style;
  @override
  Widget build(BuildContext context) =>
      CopyRegion(child: Text(text, style: style));
}

void hideFeedback(BuildContext context) =>
    context.findAncestorStateOfType<_FeedbackHostState>()?.hide();

void showFeedback(BuildContext context, String message, {bool error = false}) =>
    context.findAncestorStateOfType<_FeedbackHostState>()?.show(message, error);

class _FeedbackHost extends StatefulWidget {
  const _FeedbackHost({required this.child});
  final Widget child;
  @override
  State<_FeedbackHost> createState() => _FeedbackHostState();
}

class _FeedbackHostState extends State<_FeedbackHost> {
  Timer? timer;
  String? message;
  bool error = false;
  void hide() {
    timer?.cancel();
    if (message != null) setState(() => message = null);
  }

  void show(String value, bool failed) {
    timer?.cancel();
    setState(() {
      message = value;
      error = failed;
    });
    timer = Timer(
      Duration(seconds: error ? 7 : 2),
      () => setState(() => message = null),
    );
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Arcane.of(context).colorScheme;
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (message != null)
          Positioned(
            bottom: 20,
            left: 16,
            right: 16,
            child: IgnorePointer(
              child: Center(
                child: Semantics(
                  liveRegion: true,
                  child: Container(
                    constraints: const BoxConstraints(maxWidth: 540),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: error ? cs.error : cs.onSurface,
                      borderRadius: Arcane.controlRadius,
                      boxShadow: Arcane.shadow(cs),
                    ),
                    child: Text(
                      message!,
                      maxLines: 5,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: error ? cs.onError : cs.surface),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

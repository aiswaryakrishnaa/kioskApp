import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'webview_web_platform_stub.dart'
    if (dart.library.html) 'webview_web_platform_web.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'tv_dpad_string_editor.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

/// Landscape lock for kiosk; mount angle (normal / inverted / left / right) is
/// applied in [TvViewLayout] because Android TV often ignores orientation APIs.
final MethodChannel _kioskChannel = MethodChannel('kioskweb/kiosk');

/// Tells Android native code whether kiosk WebView is showing (screen-on + boot handling).
Future<void> _setNativeKioskActive(bool active) async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
  try {
    await _kioskChannel.invokeMethod<void>('setKioskActive', active);
  } catch (_) {}
}

Future<void> _unlockOrientations() async {
  await SystemChrome.setPreferredOrientations(DeviceOrientation.values);
}

/// Locks landscape for kiosk. **Android TV often ignores** orientation APIs; all
/// mount angles (normal / inverted / left / right) are applied in [TvViewLayout]
/// so TV behavior does not depend on hardware rotation.
Future<void> _applyKioskOrientation() async {
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);
}

Future<void> _configureAndroidWebView(WebViewController c) async {
  final android = c.platform as AndroidWebViewController?;

  if (android == null) return;

  await android.setUseWideViewPort(true);
  // await android.setLoadWithOverviewMode(true);
  await android.enableZoom(false);
}

/// Parses e.g. `1920x1080`, `1920 x 1080`, `1920,1080`.
({int? width, int? height}) _parseViewportResolution(String raw) {
  final s = raw.trim();
  if (s.isEmpty) return (width: null, height: null);
  final parts = s.toLowerCase().split(RegExp(r'[x×,;]'));
  if (parts.length < 2) return (width: null, height: null);
  final w = int.tryParse(parts[0].trim());
  final h = int.tryParse(parts[1].trim());
  if (w == null || h == null || w <= 0 || h <= 0) {
    return (width: null, height: null);
  }
  return (width: w, height: h);
}

/// For **Left** / **Right** TV mount, [TvViewLayout] rotates the WebView 90° and the layout box
/// swaps width/height. Injected viewport + CSS must use the same logical size or scaling is wrong.
({int? width, int? height}) _viewportForTvView(
  int? width,
  int? height,
  String tvView,
) {
  if (width == null || height == null) return (width: null, height: null);
  if (tvView == 'left' || tvView == 'right') {
    return (width: height, height: width);
  }
  return (width: width, height: height);
}

/// Wraps [child] so it visually matches the TV mount: normal, 180°, or ±90°.
class TvViewLayout extends StatelessWidget {
  const TvViewLayout({super.key, required this.tvView, required this.child});

  final String tvView;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final h = constraints.maxHeight;
        switch (tvView) {
          case 'inverted':
            return RotatedBox(
              quarterTurns: 2,
              child: SizedBox(width: w, height: h, child: child),
            );
          case 'right':
            return RotatedBox(
              quarterTurns: 1,
              child: SizedBox(width: h, height: w, child: child),
            );
          case 'left':
            return RotatedBox(
              quarterTurns: 3,
              child: SizedBox(width: h, height: w, child: child),
            );
          case 'normal':
          default:
            return SizedBox(width: w, height: h, child: child);
        }
      },
    );
  }
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  registerWebViewWebPlatform();
  await _unlockOrientations();
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'SMEC-Kiosk',
      debugShowCheckedModeBanner: false,
      home: const KioskShell(),
      builder: (context, child) {
        return MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(navigationMode: NavigationMode.directional),
          child: child!,
        );
      },
    );
  }
}

/// Chooses setup vs kiosk: resumes last URL after reboot when a URL is saved.
class KioskShell extends StatefulWidget {
  const KioskShell({super.key});

  @override
  State<KioskShell> createState() => _KioskShellState();
}

class _KioskShellState extends State<KioskShell> {
  Widget? _page;

  @override
  void initState() {
    super.initState();
    _boot();
  }

  Future<void> _boot() async {
    final prefs = await SharedPreferences.getInstance();
    final url = prefs.getString('url')?.trim() ?? '';
    final tvView = prefs.getString('tvView') ?? 'normal';

    if (url.isNotEmpty) {
      final vw = prefs.getInt('viewportWidth');
      final vh = prefs.getInt('viewportHeight');
      await _applyKioskOrientation();
      if (!mounted) return;
      setState(() {
        _page = WebScreen(
          url: url,
          tvView: tvView,
          viewportWidth: vw,
          viewportHeight: vh,
          onExitToSettings: _showUrlScreen,
        );
      });
    } else {
      await _unlockOrientations();
      if (!mounted) return;
      setState(() {
        _page = UrlScreen(onLaunched: _showWebScreen);
      });
      unawaited(_setNativeKioskActive(false));
    }
  }

  void _showWebScreen(
    String url,
    String tvView, {
    int? viewportWidth,
    int? viewportHeight,
  }) {
    setState(() {
      _page = WebScreen(
        url: url,
        tvView: tvView,
        viewportWidth: viewportWidth,
        viewportHeight: viewportHeight,
        onExitToSettings: _showUrlScreen,
      );
    });
  }

  void _showUrlScreen() {
    setState(() {
      _page = UrlScreen(onLaunched: _showWebScreen);
    });
    unawaited(_setNativeKioskActive(false));
  }

  @override
  Widget build(BuildContext context) {
    if (_page == null) {
      return const Scaffold(
        backgroundColor: Colors.black,
        body: Center(child: CircularProgressIndicator(color: Colors.white70)),
      );
    }
    return _page!;
  }
}

/// URL entry and TV mount options before launching the kiosk WebView.
class UrlScreen extends StatefulWidget {
  const UrlScreen({super.key, this.onLaunched});

  /// If set (e.g. from [KioskShell]), switches to web without a new [Navigator] route.
  final void Function(
    String url,
    String tvView, {
    int? viewportWidth,
    int? viewportHeight,
  })?
  onLaunched;

  @override
  State<UrlScreen> createState() => _UrlScreenState();
}

class _UrlScreenState extends State<UrlScreen> with WidgetsBindingObserver {
  final TextEditingController controller = TextEditingController();
  final TextEditingController resolutionController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final ScrollController _wideLeftScrollController = ScrollController();
  final ScrollController _wideRightScrollController = ScrollController();

  final FocusNode _urlFocus = FocusNode(debugLabel: 'kioskUrl');
  final FocusNode _resolutionFocus = FocusNode(debugLabel: 'kioskResolution');
  final FocusNode _oriNormalFocus = FocusNode(debugLabel: 'kioskTvNormal');
  final FocusNode _oriInvertedFocus = FocusNode(debugLabel: 'kioskTvInverted');
  final FocusNode _oriLeftFocus = FocusNode(debugLabel: 'kioskTvLeft');
  final FocusNode _oriRightFocus = FocusNode(debugLabel: 'kioskTvRight');
  final FocusNode _launchFocus = FocusNode(debugLabel: 'kioskLaunch');

  /// Tracks soft-keyboard visibility for [didChangeMetrics] (IME path only).
  bool _imeKeyboardOpen = false;

  // "normal" | "inverted" | "left" | "right"
  String tvView = "normal";

  /// Matches [useRemoteOnlyTextInput] without a [BuildContext] (see [tv_dpad_string_editor.dart]).
  bool get _kioskUsesRealTextFields =>
      kIsWeb ||
      defaultTargetPlatform != TargetPlatform.android ||
      kKioskForceIme ||
      !kKioskDpad;

  /// TV remote arrow-up should reopen the IME; cannot use a parent [Focus] with
  /// the same [FocusNode] as [TextField] (that causes "child into parent of itself").
  bool _imeFieldHardwareKey(KeyEvent event) {
    if (!_kioskUsesRealTextFields) return false;
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return false;
    if (event.logicalKey != LogicalKeyboardKey.arrowUp) return false;
    final node = _urlFocus.hasFocus
        ? _urlFocus
        : _resolutionFocus.hasFocus
        ? _resolutionFocus
        : null;
    if (node == null) return false;
    _reopenImeOnTap(node);
    return true;
  }

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_imeFieldHardwareKey);
    WidgetsBinding.instance.addObserver(this);
    loadSavedData();
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_imeFieldHardwareKey);
    WidgetsBinding.instance.removeObserver(this);
    _scrollController.dispose();
    _wideLeftScrollController.dispose();
    _wideRightScrollController.dispose();
    _urlFocus.dispose();
    _resolutionFocus.dispose();
    _oriNormalFocus.dispose();
    _oriInvertedFocus.dispose();
    _oriLeftFocus.dispose();
    _oriRightFocus.dispose();
    _launchFocus.dispose();
    controller.dispose();
    resolutionController.dispose();
    super.dispose();
  }

  @override
  void didChangeMetrics() {
    super.didChangeMetrics();
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (useRemoteOnlyTextInput(context)) return;
      final bottom = MediaQuery.viewInsetsOf(context).bottom;
      final open = bottom > 0.5;
      if (_imeKeyboardOpen && !open) {
        // Closing the IME with Back often leaves a TextField as primary focus on
        // Android TV with a broken input connection: taps and D-pad stop working.
        // Debounce so a URL → Next → resolution transition (brief inset flicker)
        // does not steal focus from the resolution field.
        Future.delayed(const Duration(milliseconds: 280), () {
          if (!mounted) return;
          if (useRemoteOnlyTextInput(context)) return;
          if (MediaQuery.viewInsetsOf(context).bottom > 0.5) return;
          final primary = FocusManager.instance.primaryFocus;
          if (primary == null) return;
          if (primary != _urlFocus && primary != _resolutionFocus) return;
          primary.unfocus(
            disposition: UnfocusDisposition.previouslyFocusedChild,
          );
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            if (FocusManager.instance.primaryFocus != null) return;
            _oriNormalFocus.requestFocus();
          });
        });
      }
      _imeKeyboardOpen = open;
    });
  }

  void _scheduleShowImeWhenResolutionFocused() {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!_resolutionFocus.hasFocus) return;
      try {
        SystemChannels.textInput.invokeMethod<void>('TextInput.show');
      } catch (_) {}
    });
  }

  /// True when the field that has focus is part of the URL/orientation/launch
  /// traversal. If we scroll from the parent in those cases, arrow up/down never
  /// move focus (TV remote cannot move between e.g. Normal/Left or Left/Right
  /// orientation options).
  bool get _isPrimaryFocusKioskFormField {
    final primary = FocusManager.instance.primaryFocus;
    return primary == _urlFocus ||
        primary == _resolutionFocus ||
        primary == _oriNormalFocus ||
        primary == _oriInvertedFocus ||
        primary == _oriLeftFocus ||
        primary == _oriRightFocus ||
        primary == _launchFocus;
  }

  /// TV remotes often send arrow/page keys to the focused scope, not touch scroll.
  KeyEventResult _onScrollKey(
    ScrollController scrollController,
    KeyEvent event,
  ) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (!scrollController.hasClients) return KeyEventResult.ignored;
    if (_isPrimaryFocusKioskFormField) {
      return KeyEventResult.ignored;
    }
    final pos = scrollController.position;
    const step = 96.0;
    final key = event.logicalKey;
    double target = pos.pixels;
    if (key == LogicalKeyboardKey.arrowDown) {
      target = pos.pixels + step;
    } else if (key == LogicalKeyboardKey.arrowUp) {
      target = pos.pixels - step;
    } else if (key == LogicalKeyboardKey.pageDown) {
      target = pos.pixels + pos.viewportDimension * 0.9;
    } else if (key == LogicalKeyboardKey.pageUp) {
      target = pos.pixels - pos.viewportDimension * 0.9;
    } else {
      return KeyEventResult.ignored;
    }
    scrollController.jumpTo(target.clamp(0.0, pos.maxScrollExtent).toDouble());
    return KeyEventResult.handled;
  }

  KeyEventResult _onNarrowScrollKey(FocusNode node, KeyEvent event) {
    return _onScrollKey(_scrollController, event);
  }

  KeyEventResult _onWideLeftScrollKey(FocusNode node, KeyEvent event) {
    return _onScrollKey(_wideLeftScrollController, event);
  }

  KeyEventResult _onWideRightScrollKey(FocusNode node, KeyEvent event) {
    return _onScrollKey(_wideRightScrollController, event);
  }

  Widget _scrollableColumnFocus({
    required KeyEventResult Function(FocusNode, KeyEvent) onKeyEvent,
    required Widget child,
  }) {
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: onKeyEvent,
      child: child,
    );
  }

  Future<void> loadSavedData() async {
    final prefs = await SharedPreferences.getInstance();
    controller.text = prefs.getString('url') ?? "";
    tvView = prefs.getString('tvView') ?? "normal";
    final vw = prefs.getInt('viewportWidth');
    final vh = prefs.getInt('viewportHeight');
    resolutionController.text = (vw != null && vh != null) ? '${vw}x$vh' : '';
    await _unlockOrientations();
    setState(() {});
    if (mounted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        // D-pad mode: start with URL focused for remote. IME mode: no auto-focus
        // so the soft keyboard only opens when the user taps a field.
        if (useRemoteOnlyTextInput(context)) _urlFocus.requestFocus();
      });
    }
  }

  Future<void> openWeb() async {
    String url = controller.text.trim();
    if (!url.startsWith("http")) url = "https://$url";

    final parsed = _parseViewportResolution(resolutionController.text);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('url', url);
    await prefs.setString('tvView', tvView);
    if (parsed.width != null && parsed.height != null) {
      await prefs.setInt('viewportWidth', parsed.width!);
      await prefs.setInt('viewportHeight', parsed.height!);
    } else {
      await prefs.remove('viewportWidth');
      await prefs.remove('viewportHeight');
    }

    await _applyKioskOrientation();

    if (!mounted) return;
    final launch = widget.onLaunched;
    if (launch != null) {
      launch(
        url,
        tvView,
        viewportWidth: parsed.width,
        viewportHeight: parsed.height,
      );
    } else {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => WebScreen(
            url: url,
            tvView: tvView,
            viewportWidth: parsed.width,
            viewportHeight: parsed.height,
            onExitToSettings: () {
              Navigator.pop(context);
            },
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    const poweredByLogoAsset = 'assets/smecicon.png';
    final mq = MediaQuery.of(context);
    final bottomPad = mq.viewPadding.bottom + mq.viewInsets.bottom + 72;
    // App-level [MyApp] sets [NavigationMode.directional] (TV/remote). That
    // breaks touch + soft keyboard: after dismissing the IME, taps may not
    // move focus or reopen the keyboard. Use traditional navigation for the
    // real TextField/IME path only; keep directional for D-pad-only entry.
    final touchKeyboardPath = !useRemoteOnlyTextInput(context);
    final shell = Scaffold(
      backgroundColor: const Color(0xFFF3F4F6),
      resizeToAvoidBottomInset: true,
      body: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFFFFFFFF), Color(0xFFF3F4F6)],
          ),
        ),
        child: SafeArea(
          bottom: false,
          child: FocusTraversalGroup(
            policy: OrderedTraversalPolicy(),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final showSideBySide =
                    constraints.maxWidth >= 760 &&
                    constraints.maxWidth > constraints.maxHeight * 1.05;
                if (showSideBySide) {
                  return _wideTvBody(poweredByLogoAsset, bottomPad);
                }
                return _narrowScrollBody(poweredByLogoAsset, bottomPad);
              },
            ),
          ),
        ),
      ),
    );
    if (touchKeyboardPath) {
      return MediaQuery(
        data: mq.copyWith(navigationMode: NavigationMode.traditional),
        child: shell,
      );
    }
    return shell;
  }

  // ─────────────────────────────────────────────────────────────────────────
  // WIDE TV LAYOUT — both cards equal width, same height, whole block centred
  // ─────────────────────────────────────────────────────────────────────────
  Widget _wideTvBody(String poweredByLogoAsset, double bottomPad) {
    return Center(
      child: ConstrainedBox(
        // Cap the total content width so it doesn't stretch edge-to-edge on
        // very wide (e.g. 4K) panels.
        constraints: const BoxConstraints(maxWidth: 1100),
        child: Padding(
          padding: EdgeInsets.fromLTRB(32, 16, 32, bottomPad),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _headerTitle(context),
              const SizedBox(height: 20),

              // ── Two equal cards side by side, same height ──
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Left card: URL + resolution fields
                    Expanded(
                      child: _scrollableColumnFocus(
                        onKeyEvent: _onWideLeftScrollKey,
                        child: Scrollbar(
                          controller: _wideLeftScrollController,
                          thumbVisibility: true,
                          child: SingleChildScrollView(
                            controller: _wideLeftScrollController,
                            primary: false,
                            physics: const ClampingScrollPhysics(
                              parent: AlwaysScrollableScrollPhysics(),
                            ),
                            child: _mainCard(
                              context,
                              includeOrientation: false,
                            ),
                          ),
                        ),
                      ),
                    ),

                    const SizedBox(width: 20),

                    // Right card: orientation — same Expanded flex (1)
                    Expanded(
                      child: _scrollableColumnFocus(
                        onKeyEvent: _onWideRightScrollKey,
                        child: Scrollbar(
                          controller: _wideRightScrollController,
                          thumbVisibility: true,
                          child: SingleChildScrollView(
                            controller: _wideRightScrollController,
                            primary: false,
                            physics: const ClampingScrollPhysics(
                              parent: AlwaysScrollableScrollPhysics(),
                            ),
                            child: _orientationCard(),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 24),
              _centeredLaunchAndFooter(poweredByLogoAsset),
            ],
          ),
        ),
      ),
    );
  }

  Widget _narrowScrollBody(String poweredByLogoAsset, double bottomPad) {
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _onNarrowScrollKey,
      child: Scrollbar(
        controller: _scrollController,
        thumbVisibility: true,
        child: SingleChildScrollView(
          controller: _scrollController,
          primary: false,
          padding: EdgeInsets.fromLTRB(24, 10, 24, bottomPad),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          physics: const ClampingScrollPhysics(
            parent: AlwaysScrollableScrollPhysics(),
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _headerTitle(context),
                  const SizedBox(height: 16),
                  _mainCard(context, includeOrientation: true),
                  const SizedBox(height: 20),
                  _centeredLaunchAndFooter(poweredByLogoAsset),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _headerTitle(BuildContext context) {
    final dpad = useRemoteOnlyTextInput(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'Kiosk browser',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: Colors.grey.shade800,
            fontSize: 22,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.2,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          dpad
              ? 'D-pad and OK: move; select a field, then use the on-screen keys to type (no keyboard).'
              : 'Enter the site URL and display options below.',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: Colors.grey.shade600,
            fontSize: 13,
            height: 1.35,
          ),
        ),
      ],
    );
  }

  static const double _kioskCardRadius = 20;
  static const EdgeInsets _kioskCardPadding = EdgeInsets.fromLTRB(
    18,
    16,
    18,
    14,
  );

  Widget _mainCard(BuildContext context, {required bool includeOrientation}) {
    return Material(
      elevation: 3,
      shadowColor: Colors.black26,
      borderRadius: BorderRadius.circular(_kioskCardRadius),
      child: Container(
        padding: _kioskCardPadding,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(_kioskCardRadius),
          border: Border.all(color: const Color(0xFFE5E7EB)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _fieldLabel('Website URL'),
            const SizedBox(height: 6),
            FocusTraversalOrder(
              order: const NumericFocusOrder(1),
              child: _kioskTextField(
                context: context,
                isUrl: true,
                controller: controller,
                node: _urlFocus,
                hint: 'https://your-site.com',
                goNext: () {
                  _resolutionFocus.requestFocus();
                  _scheduleShowImeWhenResolutionFocused();
                },
              ),
            ),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                _fieldLabel('Viewport resolution'),
                const SizedBox(width: 8),
                Text(
                  'optional',
                  style: TextStyle(color: Colors.grey.shade500, fontSize: 11),
                ),
              ],
            ),
            const SizedBox(height: 6),
            FocusTraversalOrder(
              order: const NumericFocusOrder(2),
              child: _kioskTextField(
                context: context,
                isUrl: false,
                controller: resolutionController,
                node: _resolutionFocus,
                hint: 'e.g. 1920×1080',
                goNext: () => _oriNormalFocus.requestFocus(),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Left/Right mount swaps dimensions to match rotation.',
              style: TextStyle(
                color: Colors.grey.shade600,
                fontSize: 11,
                height: 1.35,
              ),
            ),
            if (includeOrientation) ...[
              const SizedBox(height: 12),
              _fieldLabel('Display orientation'),
              const SizedBox(height: 8),
              _orientationRows(),
            ],
          ],
        ),
      ),
    );
  }

  /// Right column on wide TV layout only (narrow uses [_mainCard] with orientation inside).
  Widget _orientationCard() {
    return Material(
      elevation: 3,
      shadowColor: Colors.black26,
      borderRadius: BorderRadius.circular(_kioskCardRadius),
      child: Container(
        // Match the left card's padding exactly
        padding: _kioskCardPadding,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(_kioskCardRadius),
          border: Border.all(color: const Color(0xFFE5E7EB)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            _fieldLabel('Display orientation'),
            const SizedBox(height: 8),
            _orientationRows(),
          ],
        ),
      ),
    );
  }

  Widget _centeredLaunchAndFooter(String poweredByLogoAsset) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 340),
            child: SizedBox(
              height: 46,
              width: double.infinity,
              child: FocusTraversalOrder(
                order: const NumericFocusOrder(7),
                child: FilledButton(
                  focusNode: _launchFocus,
                  onPressed: openWeb,
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF2563EB),
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    textStyle: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 0.2,
                    ),
                  ),
                  child: const Text('Launch kiosk'),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 18),
        _footer(poweredByLogoAsset),
      ],
    );
  }

  Widget _footer(String poweredByLogoAsset) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'Powered by',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: Colors.grey.shade600,
            fontSize: 13,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.2,
          ),
        ),
        const SizedBox(height: 12),
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 200, maxHeight: 76),
            child: Image.asset(
              poweredByLogoAsset,
              fit: BoxFit.contain,
              errorBuilder: (context, error, stackTrace) => const Icon(
                Icons.image_not_supported_outlined,
                size: 40,
                color: Color(0xFF9CA3AF),
              ),
            ),
          ),
        ),
        const SizedBox(height: 14),
        Text(
          'Copyright © SMEC',
          style: TextStyle(
            color: Colors.grey.shade500,
            fontSize: 12,
            letterSpacing: 0.3,
          ),
          textAlign: TextAlign.center,
        ),
      ],
    );
  }

  // ── Helper widgets ──

  Widget _fieldLabel(String text) {
    return Text(
      text.toUpperCase(),
      style: TextStyle(
        color: Colors.grey.shade700,
        fontSize: 11,
        letterSpacing: 1.1,
        fontWeight: FontWeight.w600,
      ),
    );
  }

  /// Tapping the first two [TextField]s should always bring up the soft keyboard
  /// if it is hidden. When the field is still "focused" after the IME is closed
  /// (typical on Android), [requestFocus] alone is not enough: clear focus then
  /// refocus on a later frame re-attaches the input method.
  void _reopenImeOnTap(FocusNode? node) {
    if (node == null) return;
    final ctx = node.context;
    if (ctx != null && ctx.mounted) {
      final keyboardLikelyOpen = MediaQuery.viewInsetsOf(ctx).bottom > 0.5;
      if (keyboardLikelyOpen) {
        return;
      }
    }
    // Clear any stale primary focus (same node or descendant) so the embedder
    // drops the IME connection; then refocus after layout.
    FocusManager.instance.primaryFocus?.unfocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (node.context?.mounted != true) return;
      node.requestFocus();
      if (defaultTargetPlatform == TargetPlatform.android) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (node.context?.mounted != true) return;
          final bottom = MediaQuery.viewInsetsOf(node.context!).bottom;
          if (bottom < 0.5) {
            try {
              SystemChannels.textInput.invokeMethod<void>('TextInput.show');
            } catch (_) {}
          }
        });
      }
    });
  }

  Widget _styledInput({
    required TextEditingController controller,
    required String hint,
    FocusNode? focusNode,
    bool mono = false,
    TextInputType keyboardType = TextInputType.url,
    TextInputAction textInputAction = TextInputAction.done,
    ValueChanged<String>? onFieldSubmitted,
  }) {
    return TextField(
      controller: controller,
      focusNode: focusNode,
      keyboardType: keyboardType,
      textInputAction: textInputAction,
      onSubmitted: onFieldSubmitted,
      onTap: () => _reopenImeOnTap(focusNode),
      style: TextStyle(
        color: const Color(0xFF111827),
        fontSize: 14,
        fontFamily: mono ? 'monospace' : null,
      ),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: TextStyle(color: Colors.grey.shade400, fontSize: 14),
        filled: true,
        fillColor: const Color(0xFFF9FAFB),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 12,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: Color(0xFFE5E7EB)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: Color(0xFF2563EB), width: 1.5),
        ),
      ),
    );
  }

  Future<void> _openDpadStringEditor({
    required bool isUrl,
    required VoidCallback goNext,
  }) async {
    final ctl = isUrl ? controller : resolutionController;
    final s = await showTvDpadStringEditor(
      context,
      title: isUrl ? 'Website URL' : 'Viewport resolution (optional)',
      initial: ctl.text,
      urlMode: isUrl,
    );
    if (s == null) return;
    if (!mounted) return;
    setState(() => ctl.text = s);
    goNext();
  }

  Widget _remoteDpadTextLine({
    required TextEditingController c,
    required FocusNode n,
    required String hint,
    bool mono = true,
    required bool isUrl,
    required VoidCallback goNext,
  }) {
    return ListenableBuilder(
      listenable: Listenable.merge([c, n]),
      builder: (context, _) {
        final focused = n.hasFocus;
        return Focus(
          focusNode: n,
          onKeyEvent: (node, event) {
            if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
              return KeyEventResult.ignored;
            }
            final k = event.logicalKey;
            if (k == LogicalKeyboardKey.select ||
                k == LogicalKeyboardKey.enter ||
                k == LogicalKeyboardKey.numpadEnter) {
              unawaited(_openDpadStringEditor(isUrl: isUrl, goNext: goNext));
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: Material(
            color: const Color(0xFFF9FAFB),
            borderRadius: BorderRadius.circular(12),
            child: InkWell(
              onTap: () {
                unawaited(_openDpadStringEditor(isUrl: isUrl, goNext: goNext));
              },
              borderRadius: BorderRadius.circular(12),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 12,
                ),
                alignment: Alignment.centerLeft,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: focused
                        ? const Color(0xFF2563EB)
                        : const Color(0xFFE5E7EB),
                    width: focused ? 1.5 : 1,
                  ),
                ),
                child: Text(
                  c.text.isEmpty ? hint : c.text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: c.text.isEmpty
                        ? Colors.grey.shade400
                        : const Color(0xFF111827),
                    fontSize: 14,
                    fontFamily: mono ? 'monospace' : null,
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  /// URL / resolution: [TextField] + system IME by default. Optional D-pad grid
  /// on Android with `--dart-define=KIOSK_DPAD=1` (no soft keyboard).
  Widget _kioskTextField({
    required BuildContext context,
    required bool isUrl,
    required TextEditingController controller,
    required FocusNode node,
    required String hint,
    required void Function() goNext,
  }) {
    if (useRemoteOnlyTextInput(context)) {
      return _remoteDpadTextLine(
        c: controller,
        n: node,
        hint: hint,
        mono: true,
        isUrl: isUrl,
        goNext: goNext,
      );
    }
    return _styledInput(
      controller: controller,
      focusNode: node,
      hint: hint,
      mono: true,
      keyboardType: isUrl ? TextInputType.url : TextInputType.text,
      textInputAction: TextInputAction.next,
      onFieldSubmitted: (_) => goNext(),
    );
  }

  Widget _orientationRows() {
    Widget tile(
      String label,
      String value,
      FocusNode focusNode,
      NumericFocusOrder traversalOrder,
    ) {
      final selected = tvView == value;
      return FocusTraversalOrder(
        order: traversalOrder,
        child: Material(
          color: selected ? const Color(0xFFEFF6FF) : const Color(0xFFF9FAFB),
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            focusNode: focusNode,
            onTap: () => setState(() => tvView = value),
            borderRadius: BorderRadius.circular(12),
            child: Container(
              height: 42,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: selected
                      ? const Color(0xFF2563EB)
                      : const Color(0xFFE5E7EB),
                  width: selected ? 1.5 : 1,
                ),
              ),
              child: Text(
                label,
                style: TextStyle(
                  color: selected
                      ? const Color(0xFF1D4ED8)
                      : const Color(0xFF374151),
                  fontSize: 13,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: tile(
                'Normal',
                'normal',
                _oriNormalFocus,
                const NumericFocusOrder(3),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: tile(
                'Inverted',
                'inverted',
                _oriInvertedFocus,
                const NumericFocusOrder(4),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: tile(
                'Left ↺',
                'left',
                _oriLeftFocus,
                const NumericFocusOrder(5),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: tile(
                'Right ↻',
                'right',
                _oriRightFocus,
                const NumericFocusOrder(6),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Full-screen WebView kiosk with zoom controls and admin exit.
class WebScreen extends StatefulWidget {
  const WebScreen({
    super.key,
    required this.url,
    this.tvView = 'normal',
    this.viewportWidth,
    this.viewportHeight,
    this.onExitToSettings,
  });

  final String url;
  final String tvView;

  /// Optional layout size for the page viewport (injected into the page meta viewport).
  final int? viewportWidth;
  final int? viewportHeight;

  /// Called when leaving kiosk to edit URL (replaces [Navigator.pop] when using [KioskShell]).
  final VoidCallback? onExitToSettings;

  @override
  State<WebScreen> createState() => _WebScreenState();
}

class _WebScreenState extends State<WebScreen> {
  late final WebViewController controller;

  int backCount = 0;
  DateTime? lastBackPressTime;
  bool _pageLoading = true;

  void _setPageLoading(bool value) {
    if (!mounted) return;
    setState(() => _pageLoading = value);
  }

  Future<void> _enterKioskNative() async {
    try {
      await _kioskChannel.invokeMethod<void>('startLockTask');
    } catch (_) {}
  }

  Future<void> _leaveKioskNative() async {
    try {
      await _kioskChannel.invokeMethod<void>('stopLockTask');
    } catch (_) {}
  }

  Future<void> _injectViewportMetaIfNeeded() async {
    final dims = _viewportForTvView(
      widget.viewportWidth,
      widget.viewportHeight,
      widget.tvView,
    );
    final w = dims.width;
    final h = dims.height;
    if (w == null || h == null) return;
    try {
      // `height=` in viewport meta is poorly supported on Android WebView; use
      // width + initial-scale and optional body sizing instead.
      await controller.runJavaScript('''
      (function() {
        var width = $w;

        var m = document.querySelector('meta[name="viewport"]');
        if (!m) {
          m = document.createElement('meta');
          m.setAttribute('name', 'viewport');
          document.head.appendChild(m);
        }

        // Use viewport initial-scale (not CSS zoom): `zoom` on the root breaks
        // touch hit-testing vs. painted pixels on Android WebView.
        var iw = window.innerWidth || document.documentElement.clientWidth || width;
        var scale = iw / width;
        if (!isFinite(scale) || scale <= 0) scale = 1;
        if (scale > 1) scale = 1;
        if (scale < 0.05) scale = 0.05;
        m.setAttribute('content',
          'width=' + width +
          ', initial-scale=' + scale +
          ', minimum-scale=0.05, maximum-scale=5, user-scalable=yes');

      })();
      ''');
    } catch (_) {}
  }

  /// Multiplies the page viewport `initial-scale` (clamped), for on-screen zoom buttons.
  Future<void> _adjustPageZoom(double multiplier) async {
    if (multiplier <= 0) return;
    final m = multiplier.toString();
    try {
      await controller.runJavaScript('''
(function(mult) {
  var m = document.querySelector('meta[name="viewport"]');
  if (!m) {
    m = document.createElement('meta');
    m.setAttribute('name', 'viewport');
    (document.head || document.documentElement).appendChild(m);
    m.setAttribute('content',
      'width=device-width, initial-scale=1, minimum-scale=0.1, maximum-scale=5, user-scalable=yes');
  }
  var c = m.getAttribute('content') || '';
  var scale = 1;
  var sm = c.match(/initial-scale\\s*=\\s*([\\d.]+)/i);
  if (sm) scale = parseFloat(sm[1]);
  if (isNaN(scale) || scale <= 0) scale = 1;
  scale *= mult;
  if (scale > 5) scale = 5;
  if (scale < 0.1) scale = 0.1;
  if (/initial-scale\\s*=/i.test(c)) {
    c = c.replace(/initial-scale\\s*=\\s*[\\d.]+/i, 'initial-scale=' + scale);
  } else {
    c = (c ? c.replace(/,\\s*\$/, '').trim() + ', ' : '') + 'initial-scale=' + scale;
  }
  m.setAttribute('content', c);
})($m);
''');
    } catch (_) {}
  }

  Future<void> _beginLoad() async {
    await _configureAndroidWebView(controller);
    await controller.loadRequest(Uri.parse(widget.url));
  }

  @override
  void initState() {
    super.initState();
    unawaited(_setNativeKioskActive(true));
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    unawaited(_applyKioskOrientation());
    _enterKioskNative();

    controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (_) {
            _setPageLoading(true);

            _injectViewportMetaIfNeeded();
          },

          onPageFinished: (_) {
            _setPageLoading(false);
          },

          onWebResourceError: (_) {
            _setPageLoading(false);
            Future.delayed(const Duration(seconds: 3), () {
              if (mounted) controller.reload();
            });
          },
        ),
      );

    unawaited(_beginLoad());
  }

  @override
  void dispose() {
    unawaited(_setNativeKioskActive(false));
    _leaveKioskNative();
    super.dispose();
  }

  Future<bool> onBackPressed() async {
    final now = DateTime.now();
    if (lastBackPressTime == null ||
        now.difference(lastBackPressTime!) > const Duration(seconds: 2)) {
      backCount = 0;
    }
    lastBackPressTime = now;
    backCount++;

    if (backCount == 2) {
      backCount = 0;
      showExitDialog();
    }
    return false;
  }

  Future<void> _exitToSettings() async {
    await _leaveKioskNative();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    await _unlockOrientations();
    if (!mounted) return;
    final cb = widget.onExitToSettings;
    if (cb != null) {
      cb();
    } else {
      Navigator.pop(context);
    }
  }

  void showExitDialog() {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text("Admin Access"),
        content: const Text("Do you want to change URL?"),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text("Cancel"),
          ),
          TextButton(
            onPressed: () async {
              Navigator.pop(context);
              await _exitToSettings();
            },
            child: const Text("Change URL"),
          ),
        ],
      ),
    );
  }

  /// Android: [TvViewLayout] rotation (left/right/inverted) misaligns pointer
  /// hit-testing with the default surface-backed WebView, so those mounts use
  /// hybrid composition. For **normal** mount, hybrid is off (plugin default):
  /// forcing hybrid on some TV / Mali GPUs causes gralloc errors and a page that
  /// looks interactive but does not receive mouse or touch.
  Widget _kioskWebViewWidget(BuildContext context) {
    final textDir = Directionality.maybeOf(context) ?? TextDirection.ltr;
    if (!kIsWeb &&
        defaultTargetPlatform == TargetPlatform.android &&
        widget.tvView != 'normal') {
      return WebViewWidget.fromPlatformCreationParams(
        params:
            AndroidWebViewWidgetCreationParams.fromPlatformWebViewWidgetCreationParams(
              PlatformWebViewWidgetCreationParams(
                controller: controller.platform,
                layoutDirection: textDir,
              ),
              displayWithHybridComposition: true,
            ),
      );
    }
    return WebViewWidget(controller: controller, layoutDirection: textDir);
  }

  Widget _zoomControlButton({
    required IconData icon,
    required VoidCallback onPressed,
  }) {
    return Material(
      color: Colors.black54,
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onPressed,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Icon(icon, color: Colors.white, size: 28),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (bool didPop, dynamic result) async {
        if (didPop) return;
        await onBackPressed();
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: TvViewLayout(
          tvView: widget.tvView,
          child: Stack(
            fit: StackFit.expand,
            children: [
              _kioskWebViewWidget(context),
              // Thin bar only: a full-screen overlay (even with [IgnorePointer]) can still
              // confuse platform-view hit testing on some Android TV / WebView builds.
              if (_pageLoading)
                const Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  child: IgnorePointer(
                    child: ColoredBox(
                      color: Color(0xCC000000),
                      child: SizedBox(
                        height: 3,
                        child: LinearProgressIndicator(
                          minHeight: 3,
                          color: Colors.white70,
                          backgroundColor: Colors.black26,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

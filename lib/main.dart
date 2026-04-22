import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'webview_web_platform_stub.dart'
    if (dart.library.html) 'webview_web_platform_web.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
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
  final AndroidWebViewController? android =
      c.platform as AndroidWebViewController?;
  if (android == null) return;
  // Wide viewport; page zoom uses viewport `initial-scale` in JS + pinch, not `setTextZoom`.
  await android.setUseWideViewPort(true);
  await android.enableZoom(true);
  await android.setTextZoom(100);
  await android.setVerticalScrollBarEnabled(false);
  await android.setHorizontalScrollBarEnabled(false);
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
    return const MaterialApp(
      debugShowCheckedModeBanner: false,
      home: KioskShell(),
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

class _UrlScreenState extends State<UrlScreen> {
  final TextEditingController controller = TextEditingController();
  final TextEditingController resolutionController = TextEditingController();

  // "normal" | "inverted" | "left" | "right"
  String tvView = "normal";

  @override
  void initState() {
    super.initState();
    loadSavedData();
  }

  @override
  void dispose() {
    controller.dispose();
    resolutionController.dispose();
    super.dispose();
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
  }

  /// Opens Android’s Home-role / default-launcher flow (Google TV often has no Settings entry).
  Future<void> _openAndroidHomePicker() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      final tried = await _kioskChannel.invokeMethod<bool>('requestDefaultHome');
      if (!mounted) return;
      if (tried == false) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('kioskweb is already set as the default Home app.'),
          ),
        );
      }
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('This TV did not open Home setup. Try ADB from a PC (see note below).'),
        ),
      );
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

  Widget _chip(String label, String value) {
    return ChoiceChip(
      label: Text(label),
      selected: tvView == value,
      onSelected: (_) => setState(() => tvView = value),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: Colors.grey[900],
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      "Kiosk Browser",
                      style: TextStyle(color: Colors.white, fontSize: 22),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 20),

                    TextField(
                      controller: controller,
                      style: const TextStyle(color: Colors.white),
                      decoration: const InputDecoration(
                        hintText: "Enter URL",
                        hintStyle: TextStyle(color: Colors.grey),
                        border: OutlineInputBorder(),
                      ),
                    ),

                    const SizedBox(height: 16),

                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        "Viewport resolution (optional)",
                        style: TextStyle(color: Colors.grey[400], fontSize: 12),
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: resolutionController,
                      style: const TextStyle(color: Colors.white),
                      keyboardType: TextInputType.text,
                      decoration: const InputDecoration(
                        hintText:
                            "e.g. 1920x1080 — TV size; Left/Right mount swaps to match rotation",
                        hintStyle: TextStyle(color: Colors.grey),
                        border: OutlineInputBorder(),
                      ),
                    ),

                    const SizedBox(height: 20),

                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        "TV View",
                        style: TextStyle(color: Colors.grey[400], fontSize: 12),
                      ),
                    ),
                    const SizedBox(height: 8),

                    // Row 1: Normal | Inverted
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        _chip("Normal", "normal"),
                        const SizedBox(width: 10),
                        _chip("Inverted", "inverted"),
                      ],
                    ),
                    const SizedBox(height: 8),

                    // Row 2: Left | Right
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        _chip("Left  ↺", "left"),
                        const SizedBox(width: 10),
                        _chip("Right ↻", "right"),
                      ],
                    ),

                    const SizedBox(height: 24),

                    ElevatedButton(
                      onPressed: openWeb,
                      child: const Text("Launch"),
                    ),
                    if (!kIsWeb &&
                        defaultTargetPlatform == TargetPlatform.android) ...[
                      const SizedBox(height: 16),
                      TextButton(
                        onPressed: _openAndroidHomePicker,
                        child: const Text('Set as TV Home (system picker)'),
                      ),
                      Text(
                        'Many Google TVs hide “default Home” in Settings. This button asks '
                        'Android for the Home-app dialog when the OS supports it. If the TV '
                        'still blocks third-party Home, from a PC with ADB run:\n'
                        'adb shell cmd package set-home-activity '
                        'com.example.kioskweb/com.example.kioskweb.MainActivity',
                        style: TextStyle(color: Colors.grey[600], fontSize: 11, height: 1.35),
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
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
  var height = $h;
  var m = document.querySelector('meta[name="viewport"]');
  if (!m) {
    m = document.createElement('meta');
    m.setAttribute('name', 'viewport');
    (document.head || document.documentElement).appendChild(m);
  }
  m.setAttribute('content',
    'width=' + width + ', initial-scale=1.0, minimum-scale=0.25, maximum-scale=5.0, viewport-fit=cover');
  var s = document.getElementById('kioskweb-viewport-style');
  if (!s) {
    s = document.createElement('style');
    s.id = 'kioskweb-viewport-style';
    (document.head || document.documentElement).appendChild(s);
  }
  s.textContent = 'html, body { margin:0; padding:0; width:' + width + 'px; min-height:' + height + 'px; box-sizing:border-box; }';
})();
''');
    } catch (_) {}
  }

  /// When no custom TV resolution is set: scale viewport so content fits the WebView width.
  Future<void> _injectFitWidthOverviewViewport() async {
    if (widget.viewportWidth != null && widget.viewportHeight != null) return;

    try {
      await controller.runJavaScript(r'''
(function() {
  var doc = document.documentElement;
  var body = document.body;

  var fullWidth = Math.max(
    doc.scrollWidth,
    body ? body.scrollWidth : 0,
    doc.offsetWidth,
    window.innerWidth
  );

  var screenWidth = window.innerWidth;

  if (!fullWidth || !screenWidth) return;

  var scale = screenWidth / fullWidth;

  if (scale > 1) scale = 1;
  if (scale < 0.05) scale = 0.05;

  var meta = document.querySelector('meta[name="viewport"]');
  if (!meta) {
    meta = document.createElement('meta');
    meta.name = 'viewport';
    document.head.appendChild(meta);
  }

  meta.setAttribute(
    'content',
    'width=' + fullWidth +
    ', initial-scale=' + scale +
    ', minimum-scale=0.05, maximum-scale=5, user-scalable=yes'
  );

  document.body.style.margin = "0";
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

  /// Applies [_injectFitWidthOverviewViewport] on a short schedule so the zoomed-out
  /// fit is the default once layout/fonts/images settle (not a one-frame full-scale flash).
  void _scheduleDefaultFitWidthOverview() {
    if (widget.viewportWidth != null && widget.viewportHeight != null) return;
    Future<void> apply() async {
      if (!mounted) return;
      await _injectFitWidthOverviewViewport();
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(() async {
        await apply();
        await Future<void>.delayed(const Duration(milliseconds: 120));
        await apply();
        await Future<void>.delayed(const Duration(milliseconds: 220));
        await apply();
        await Future<void>.delayed(const Duration(milliseconds: 400));
        await apply();
      }());
    });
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
            unawaited(_injectViewportMetaIfNeeded());
            if (widget.viewportWidth == null ||
                widget.viewportHeight == null) {
              unawaited(
                Future<void>.delayed(const Duration(milliseconds: 160), () async {
                  if (!mounted) return;
                  await _injectFitWidthOverviewViewport();
                }),
              );
            }
          },
          onPageFinished: (_) {
            _setPageLoading(false);
            if (widget.viewportWidth != null &&
                widget.viewportHeight != null) {
              unawaited(_injectViewportMetaIfNeeded());
            } else {
              _scheduleDefaultFitWidthOverview();
            }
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
        body: Focus(
          autofocus: true,
          child: TvViewLayout(
            tvView: widget.tvView,
            child: Stack(
              fit: StackFit.expand,
              children: [
                WebViewWidget(controller: controller),
                if (_pageLoading)
                  const ColoredBox(
                    color: Colors.black,
                    child: Center(
                      child: CircularProgressIndicator(
                        color: Colors.white70,
                      ),
                    ),
                  ),
                Positioned(
                  right: 12,
                  bottom: 24,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _zoomControlButton(
                        icon: Icons.zoom_in,
                        onPressed: () =>
                            unawaited(_adjustPageZoom(1.2)),
                      ),
                      const SizedBox(height: 12),
                      _zoomControlButton(
                        icon: Icons.zoom_out,
                        onPressed: () =>
                            unawaited(_adjustPageZoom(1 / 1.2)),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// D-pad string entry for TV / remote-only input (no soft keyboard / IME).
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';

/// `true` = always use a classic [TextField] and IME (debug on a TV or tablet).
const bool kKioskForceIme = bool.fromEnvironment('KIOSK_IME', defaultValue: false);

/// `true` = always use the D-pad on-screen key grid on Android (any size; for
/// portrait or non-standard kiosks). Use with: `--dart-define=KIOSK_DPAD=1`
const bool kKioskDpad = bool.fromEnvironment('KIOSK_DPAD', defaultValue: false);

/// Whether to use the in-app D-pad key grid instead of the system soft keyboard
/// (IME). Default is **false**: normal [TextField] + IME, keyboard when the
/// field is focused. Set `--dart-define=KIOSK_DPAD=1` for remote-only TV entry.
bool useRemoteOnlyTextInput(BuildContext context) {
  if (kKioskForceIme) return false;
  if (kIsWeb) return false;
  if (defaultTargetPlatform != TargetPlatform.android) return false;
  return kKioskDpad;
}

Future<String?> showTvDpadStringEditor(
  BuildContext context, {
  required String title,
  required String initial,
  bool urlMode = true,
}) {
  return showDialog<String>(
    context: context,
    barrierDismissible: false,
    useSafeArea: true,
    builder: (ctx) => _TvDpadStringEditor(
      title: title,
      initial: initial,
      urlMode: urlMode,
    ),
  );
}

class _TvDpadStringEditor extends StatefulWidget {
  const _TvDpadStringEditor({
    required this.title,
    required this.initial,
    required this.urlMode,
  });

  final String title;
  final String initial;
  final bool urlMode;

  @override
  State<_TvDpadStringEditor> createState() => _TvDpadStringEditorState();
}

class _TvDpadStringEditorState extends State<_TvDpadStringEditor> {
  late String _value;
  int _ord = 0;

  @override
  void initState() {
    super.initState();
    _value = widget.initial;
  }

  void _add(String ch) {
    setState(() => _value = _value + ch);
  }

  void _backspace() {
    if (_value.isEmpty) return;
    setState(() {
      _value = _value.substring(0, _value.length - 1);
    });
  }

  void _clear() {
    setState(() => _value = '');
  }

  /// Single traversal scope for the whole dialog (content + action buttons).
  Widget _n(Widget child) {
    return FocusTraversalOrder(
      order: NumericFocusOrder((++_ord).toDouble()),
      child: child,
    );
  }

  Widget _charKey(String ch, {int flex = 1, double minHeight = 40}) {
    final show = ch == ' ' ? '␣' : ch;
    return _n(
      Expanded(
        flex: flex,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: minHeight, minWidth: 0),
          child: OutlinedButton(
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
              side: const BorderSide(color: Color(0xFF93C5FD)),
              backgroundColor: const Color(0xFFDBEAFE),
              foregroundColor: const Color(0xFF1D4ED8),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            onPressed: () => _add(ch),
            child: FittedBox(
              child: Text(
                show,
                textAlign: TextAlign.center,
                maxLines: 1,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _wideAction(String label, VoidCallback onPressed) {
    return _n(
      Expanded(
        child: FilledButton(
          onPressed: onPressed,
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFF1E3A5F),
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          child: FittedBox(
            child: Text(
              label,
              textAlign: TextAlign.center,
              maxLines: 1,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    _ord = 0;
    return FocusTraversalGroup(
      policy: OrderedTraversalPolicy(),
      child: AlertDialog(
        title: Text(
          widget.title,
          style: const TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w600,
          ),
        ),
        content: SingleChildScrollView(
          child: SizedBox(
            width: (MediaQuery.sizeOf(context).shortestSide * 0.9).clamp(
              120.0,
              800.0,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Material(
                  color: const Color(0xFFF3F4F6),
                  borderRadius: BorderRadius.circular(10),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                    child: Text(
                      _value.isEmpty ? '…' : _value,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: _value.isEmpty
                            ? const Color(0xFF9CA3AF)
                            : const Color(0xFF111827),
                        fontSize: 14,
                        fontFamily: 'monospace',
                      ),
                    ),
                  ),
                ),
                if (widget.urlMode) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      _wideAction('https://', () {
                        setState(() {
                          if (_value.startsWith('http://') ||
                              _value.startsWith('https://')) {
                            return;
                          }
                          _value = 'https://$_value';
                        });
                      }),
                      const SizedBox(width: 6),
                      _wideAction('http://', () {
                        setState(() {
                          if (_value.startsWith('http://') ||
                              _value.startsWith('https://')) {
                            return;
                          }
                          _value = 'http://$_value';
                        });
                      }),
                    ],
                  ),
                ],
                const SizedBox(height: 8),
                if (widget.urlMode) ..._urlBlock() else ..._resBlock(),
              ],
            ),
          ),
        ),
        actions: [
          _n(
            OutlinedButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
          ),
          _n(
            FilledButton(
              onPressed: () => Navigator.of(context).pop(_value),
              child: const Text('Done'),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _urlBlock() {
    const rows = <List<String>>[
      ['0', '1', '2', '3', '4', '5', '6', '7', '8', '9'],
      ['q', 'w', 'e', 'r', 't', 'y', 'u', 'i', 'o', 'p'],
      ['a', 's', 'd', 'f', 'g', 'h', 'j', 'k', 'l', '.'],
      ['z', 'x', 'c', 'v', 'b', 'n', 'm', '-', '_', '@'],
    ];
    final w = <Widget>[];
    for (final r in rows) {
      w.add(Row(
        mainAxisSize: MainAxisSize.min,
        children: r.map((c) => _charKey(c, flex: 1)).toList(),
      ));
      w.add(const SizedBox(height: 6));
    }
    w.add(
      Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final c in [':', '/', '?', '&', '=', '%', '#', '~', ' '])
            _charKey(c, flex: 1, minHeight: 38),
        ],
      ),
    );
    w.add(const SizedBox(height: 8));
    w.add(
      Row(
        children: [
          _n(
            Expanded(
              child: FilledButton(
                onPressed: _backspace,
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF374151),
                  padding: const EdgeInsets.symmetric(vertical: 10),
                ),
                child: const Text('Backspace'),
              ),
            ),
          ),
          const SizedBox(width: 6),
          _n(
            Expanded(
              child: FilledButton(
                onPressed: _clear,
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF991B1B),
                  padding: const EdgeInsets.symmetric(vertical: 10),
                ),
                child: const Text('Clear all'),
              ),
            ),
          ),
        ],
      ),
    );
    return w;
  }

  List<Widget> _resBlock() {
    return [
      Row(
        children: [
          for (int i = 0; i < 10; i++) _charKey('$i', flex: 1),
        ],
      ),
      const SizedBox(height: 6),
      Row(
        children: [
          for (final c in ['x', 'X', '×', ',', ' ']) _charKey(c, flex: 1),
        ],
      ),
      const SizedBox(height: 8),
      Row(
        children: [
          _n(
            Expanded(
              child: FilledButton(
                onPressed: _backspace,
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF374151),
                  padding: const EdgeInsets.symmetric(vertical: 10),
                ),
                child: const Text('Backspace'),
              ),
            ),
          ),
          const SizedBox(width: 6),
          _n(
            Expanded(
              child: FilledButton(
                onPressed: _clear,
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFF991B1B),
                  padding: const EdgeInsets.symmetric(vertical: 10),
                ),
                child: const Text('Clear all'),
              ),
            ),
          ),
        ],
      ),
    ];
  }
}

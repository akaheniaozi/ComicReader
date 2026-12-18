import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../core/reading_preferences.dart';

/// A replacement route is mounted before its predecessor is disposed.
class ImmersiveReader extends StatefulWidget {
  const ImmersiveReader({
    super.key,
    required this.options,
    required this.child,
  });
  final ReadingPreferences? options;
  final Widget child;
  @override
  State<ImmersiveReader> createState() => _ImmersiveReaderState();
}

class _ImmersiveReaderState extends State<ImmersiveReader>
    with WidgetsBindingObserver {
  static const _channel = MethodChannel('bilimanga/readingBars');
  static final _readers = <_ImmersiveReaderState>[];
  static bool _hidden = false;
  static Future<void> _apply({bool force = false}) async {
    final hide = _readers.lastOrNull?.widget.options?.immersive ?? false;
    if (!force && _hidden == hide) return;
    _hidden = hide;
    try {
      await _channel.invokeMethod<void>('set', hide);
    } on MissingPluginException {
      /* No Android window in widget tests. */
    } on PlatformException {
      await SystemChrome.setEnabledSystemUIMode(
        hide ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
      );
    }
  }

  void _changed() => unawaited(_apply());
  @override
  void initState() {
    super.initState();
    _readers.add(this);
    WidgetsBinding.instance.addObserver(this);
    widget.options?.addListener(_changed);
    _changed();
  }

  @override
  void didUpdateWidget(ImmersiveReader oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.options != oldWidget.options) {
      oldWidget.options?.removeListener(_changed);
      widget.options?.addListener(_changed);
      _changed();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _readers.last == this) {
      unawaited(_apply(force: true));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.options?.removeListener(_changed);
    _readers.remove(this);
    _changed();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

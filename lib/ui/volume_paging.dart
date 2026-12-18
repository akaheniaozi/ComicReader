import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// 僅由前景且未被選單遮住的閱讀路由接管實體按鍵。
class VolumePaging extends StatefulWidget {
  const VolumePaging({
    super.key,
    required this.enabled,
    required this.reverse,
    required this.turn,
    required this.child,
  });
  final bool enabled, reverse;
  final ValueChanged<bool> turn;
  final Widget child;

  @override
  State<VolumePaging> createState() => _VolumePagingState();
}

class _VolumePagingState extends State<VolumePaging>
    with WidgetsBindingObserver {
  static const _channel = MethodChannel('bilimanga/volume');
  static _VolumePagingState? _owner;
  bool _current = false;
  bool _foreground =
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _current = ModalRoute.isCurrentOf(context) ?? false;
    _sync();
  }

  @override
  void didUpdateWidget(VolumePaging oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _sync();
  }

  Future<void> _enable(bool value) async {
    try {
      await _channel.invokeMethod<void>('enable', value);
    } on MissingPluginException {
      // 非 Android 平台不攔截音量鍵。
    }
  }

  void _sync() {
    if (_current && _foreground && widget.enabled) {
      if (_owner == this) return;
      _owner = this;
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'turn' &&
            mounted &&
            _owner == this &&
            call.arguments is bool) {
          widget.turn((call.arguments as bool) != widget.reverse);
        }
      });
      unawaited(_enable(true));
    } else if (_owner == this) {
      _owner = null;
      _channel.setMethodCallHandler(null);
      unawaited(_enable(false));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _current = false;
    _sync();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

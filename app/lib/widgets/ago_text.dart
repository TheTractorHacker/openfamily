import 'dart:async';

import 'package:flutter/widgets.dart';

/// Rebuilds [builder] about twice a minute, so "2 min ago" stays true while nothing else on the
/// screen changes: a phone that went quiet must never keep reading "now".
///
/// All of them share one timer, which only runs while at least one is on screen.
class MinuteBuilder extends StatelessWidget {
  const MinuteBuilder({super.key, required this.builder});

  final Widget Function(BuildContext context, DateTime now) builder;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _HalfMinute.instance,
        builder: (BuildContext context, _) => builder(context, DateTime.now()),
      );
}

class _HalfMinute extends ChangeNotifier {
  _HalfMinute._();

  static final _HalfMinute instance = _HalfMinute._();

  Timer? _timer;

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    _timer ??= Timer.periodic(const Duration(seconds: 30), (_) => notifyListeners());
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (hasListeners) return;
    _timer?.cancel();
    _timer = null;
  }
}

import 'dart:async';

import 'package:material_ui/material_ui.dart';

/// Tracks the navigator's routes so a sign-out can drop every route above the first one before the ChatStore goes.
///
/// Any route still mounted when the ChatStore leaves the tree rebuilds without it and throws
/// ProviderNotFoundException. So pushed routes are removed (not popped, which would animate), and routes already
/// playing their exit animation, such as a confirm dialog that just closed, are waited for.
class PushedRoutes extends NavigatorObserver {
  /// A stuck exit animation (muted tickers in the background) must not hold the sign-out forever.
  static const _exitTimeout = Duration(seconds: 1);

  final _routes = <Route<dynamic>>[];
  final _leaving = <Route<dynamic>, _Exit>{};

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => _routes.add(route);

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _routes.remove(route);
    _waitForExit(route);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) => _routes.remove(route);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (newRoute == null) return;
    final index = oldRoute == null ? -1 : _routes.indexOf(oldRoute);
    if (index < 0) {
      _routes.add(newRoute);
    } else {
      _routes[index] = newRoute;
    }
  }

  /// Removes every route except the first, top first and with no animation, then waits until the routes that were
  /// already leaving are gone.
  Future<void> clear() async {
    final navigator = this.navigator;
    if (navigator == null) return;
    for (final route in _routes.reversed.toList()) {
      if (!route.isFirst) navigator.removeRoute(route);
    }
    if (_leaving.isEmpty) return;
    await Future.wait([for (final exit in _leaving.values) exit.done.future])
        .timeout(_exitTimeout, onTimeout: _forgetStuckExits);
    await WidgetsBinding.instance.endOfFrame; // the navigator drops their overlay entries in this frame
  }

  /// A route whose exit timed out (e.g. disposed mid-exit) will never report it, so stop tracking it: later
  /// sign-outs must not wait for it again, and the status listener must not pin it.
  List<void> _forgetStuckExits() {
    for (final exit in _leaving.values) {
      exit.cancel();
    }
    _leaving.clear();
    return const [];
  }

  void _waitForExit(Route<dynamic> route) {
    final animation = route is TransitionRoute ? route.animation : null;
    if (animation == null || animation.isDismissed) return;
    final done = Completer<void>();
    void onStatus(AnimationStatus status) {
      if (status != AnimationStatus.dismissed) return;
      animation.removeStatusListener(onStatus);
      _leaving.remove(route);
      done.complete();
    }

    animation.addStatusListener(onStatus);
    _leaving[route] = _Exit(done, () => animation.removeStatusListener(onStatus));
  }

  /// Number of routes still tracked as playing their exit animation.
  @visibleForTesting
  int get leavingCount => _leaving.length;
}

/// A route's pending exit: completes when its animation is dismissed; [cancel] stops listening for that.
class _Exit {
  const _Exit(this.done, this.cancel);

  final Completer<void> done;
  final VoidCallback cancel;
}

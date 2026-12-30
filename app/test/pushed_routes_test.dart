import 'package:aurora_chat/ui/pushed_routes.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('an exit that never finishes is dropped after the timeout, so the next sign-out does not wait', (
    tester,
  ) async {
    final observer = PushedRoutes();
    final tickersOn = ValueNotifier<bool>(true);
    addTearDown(tickersOn.dispose);
    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: [observer],
        builder: (context, child) => ValueListenableBuilder<bool>(
          valueListenable: tickersOn,
          builder: (context, enabled, _) => TickerMode(enabled: enabled, child: child!),
        ),
        home: const Text('home'),
      ),
    );
    final navigator = observer.navigator!;
    navigator.push(MaterialPageRoute<void>(builder: (_) => const Text('pushed')));
    await tester.pumpAndSettle();

    tickersOn.value = false; // muted tickers: the exit animation below never reaches its end
    await tester.pump();
    navigator.pop();
    await tester.pump();
    expect(observer.leavingCount, 1);

    var cleared = false;
    observer.clear().then((_) => cleared = true);
    await tester.pump(const Duration(milliseconds: 999));
    expect(cleared, isFalse, reason: 'waits for the exit up to the timeout');
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump();
    expect(cleared, isTrue);
    expect(observer.leavingCount, 0, reason: 'the stuck exit is forgotten');

    var clearedAgain = false;
    observer.clear().then((_) => clearedAgain = true);
    await tester.pump();
    expect(clearedAgain, isTrue, reason: 'nothing left to wait for');
  });
}

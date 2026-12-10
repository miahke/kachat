import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nym_bar/features/settings/cache_pm_action.dart';

void main() {
  test('cancel keeps PM caching enabled and does not clear data', () async {
    var cachingEnabled = true;
    var clears = 0;

    final result = await disablePmCacheAndClear(
      confirm: () async => false,
      disableCacheIfCurrent: () {
        cachingEnabled = false;
        return true;
      },
      clear: () async {
        clears++;
      },
    );

    expect(result, CachePmClearResult.cancelled);
    expect(cachingEnabled, isTrue);
    expect(clears, 0);
  });

  test(
    'account switch after confirmation prevents disabling the new session',
    () async {
      var cachingEnabled = true;
      var clears = 0;

      final result = await disablePmCacheAndClear(
        confirm: () async => true,
        disableCacheIfCurrent: () => false,
        clear: () async {
          clears++;
        },
      );

      expect(result, CachePmClearResult.cancelled);
      expect(cachingEnabled, isTrue);
      expect(clears, 0);
    },
  );

  test(
    'failed clear keeps caching off and retry does not re-enable it',
    () async {
      var cachingEnabled = true;
      var clears = 0;

      final result = await disablePmCacheAndClear(
        confirm: () async => true,
        disableCacheIfCurrent: () {
          cachingEnabled = false;
          return true;
        },
        clear: () async {
          clears++;
          throw StateError('simulated cache error');
        },
      );

      expect(result, CachePmClearResult.failed);
      expect(cachingEnabled, isFalse);

      final retried = await retryPmCacheClear(
        cachingEnabled: cachingEnabled,
        clear: () async {
          clears++;
        },
      );
      expect(retried, isTrue);
      expect(cachingEnabled, isFalse);
      expect(clears, 2);

      final blocked = await retryPmCacheClear(
        cachingEnabled: true,
        clear: () async {
          clears++;
        },
      );
      expect(blocked, isFalse);
      expect(clears, 2);
    },
  );

  testWidgets('failed off state shows an explicit retry action', (
    tester,
  ) async {
    var retries = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CachePmClearRetry(
            cachingEnabled: false,
            pending: false,
            failed: true,
            onRetry: () => retries++,
          ),
        ),
      ),
    );

    expect(
      find.text('Could not clear cached private chats. Try again.'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('cachePmClearRetry')));
    expect(retries, 1);
  });

  testWidgets('a reopened settings row stays locked until account clear ends', (
    tester,
  ) async {
    final accountClearPending = ValueNotifier(true);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ValueListenableBuilder<bool>(
            valueListenable: accountClearPending,
            builder: (context, pending, _) => CachePmClearRetry(
              cachingEnabled: false,
              pending: pending,
              failed: true,
              onRetry: _noop,
            ),
          ),
        ),
      ),
    );

    expect(find.byKey(const ValueKey('cachePmClearRetry')), findsOneWidget);
    expect(
      tester
          .widget<TextButton>(find.byKey(const ValueKey('cachePmClearRetry')))
          .onPressed,
      isNull,
    );
    accountClearPending.value = false;
    await tester.pump();
    expect(
      tester
          .widget<TextButton>(find.byKey(const ValueKey('cachePmClearRetry')))
          .onPressed,
      isNotNull,
    );
    accountClearPending.dispose();
  });
}

void _noop() {}

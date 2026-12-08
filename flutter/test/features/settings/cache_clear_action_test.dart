import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nym_bar/features/settings/cache_clear_action.dart';

void main() {
  testWidgets('successful cache clear closes settings after confirmation', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: _Home()));
    await tester.tap(find.text('Open settings'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('clear-cache')));
    await tester.pumpAndSettle();
    expect(find.text('Confirm cache clear?'), findsOneWidget);
    await tester.tap(find.text('Clear'));
    await tester.pumpAndSettle();

    expect(find.text('Home'), findsOneWidget);
    expect(find.text('Settings are open'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('failed cache clear keeps settings open and reports an error', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: _Home(fail: true)));
    await tester.tap(find.text('Open settings'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('clear-cache')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Clear'));
    await tester.pumpAndSettle();

    expect(find.text('Settings are open'), findsOneWidget);
    expect(
      find.text('Could not clear local storage cache. Try again.'),
      findsOneWidget,
    );
    expect(find.text('Home'), findsNothing);
    expect(find.text('Local storage cache cleared.'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

class _Home extends StatelessWidget {
  const _Home({this.fail = false});
  final bool fail;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('Home'),
          TextButton(
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute<void>(
                builder: (_) => _SettingsHarness(fail: fail),
              ),
            ),
            child: const Text('Open settings'),
          ),
        ],
      ),
    ),
  );
}

class _SettingsHarness extends StatefulWidget {
  const _SettingsHarness({required this.fail});
  final bool fail;

  @override
  State<_SettingsHarness> createState() => _SettingsHarnessState();
}

class _SettingsHarnessState extends State<_SettingsHarness> {
  final _clear = CacheClearCoordinator();
  String? _error;

  Future<void> _runClear() => _clear.run(
    confirm: () async =>
        await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            content: const Text('Confirm cache clear?'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Clear'),
              ),
            ],
          ),
        ) ??
        false,
    clear: () async {
      if (widget.fail) throw StateError('simulated cache error');
    },
    onSuccess: () {
      if (mounted) Navigator.of(context).pop();
    },
    onFailure: (_) {
      if (mounted) {
        setState(
          () => _error = 'Could not clear local storage cache. Try again.',
        );
      }
    },
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text('Settings are open'),
        TextButton(
          key: const ValueKey('clear-cache'),
          onPressed: _runClear,
          child: const Text('Clear cache'),
        ),
        if (_error != null) Text(_error!),
      ],
    ),
  );
}

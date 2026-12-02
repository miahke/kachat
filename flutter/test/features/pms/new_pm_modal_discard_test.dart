import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nym_bar/core/theme/nym_colors.dart';
import 'package:nym_bar/core/theme/nym_theme.dart';
import 'package:nym_bar/features/pms/new_pm_modal.dart';
import 'package:nym_bar/widgets/common/app_dialog.dart' show AppDialogResult;
import 'package:nym_bar/widgets/common/nym_sheet.dart';
import 'package:nym_bar/services/storage/key_value_store.dart';
import 'package:nym_bar/state/settings_provider.dart';
import 'package:nym_bar/widgets/common/dialog_button.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
  });

  Future<void> pumpModal(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final store = await KeyValueStore.open();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [keyValueStoreProvider.overrideWithValue(store)],
        child: MaterialApp(
          theme: buildNymThemeData(
            resolveNymColors(
              theme: NymThemeKey.matrix,
              brightness: Brightness.dark,
              solidUi: true,
            ),
          ),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                key: const ValueKey('open-new-pm'),
                onPressed: () => NewPmModal.open(context),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('open-new-pm')));
    await tester.pumpAndSettle();
  }

  Future<void> enterDirtyText(WidgetTester tester) async {
    await tester.enterText(
      find.byKey(const ValueKey('new-pm-message')),
      'draft',
    );
    await tester.pump();
  }

  testWidgets('Cancel asks before discarding a draft and Keep retains it', (
    tester,
  ) async {
    await pumpModal(tester);
    await enterDirtyText(tester);

    await tester.tap(
      find.byWidgetPredicate(
        (widget) =>
            widget is DialogButton && widget.role == DialogButtonRole.secondary,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('DISCARD CHANGES?'), findsOneWidget);

    await tester.tap(find.text('KEEP'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('new-pm-message')), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('new-pm-message')))
          .controller!
          .text,
      'draft',
    );
  });

  testWidgets('close button asks before discarding and Discard closes', (
    tester,
  ) async {
    await pumpModal(tester);
    await enterDirtyText(tester);

    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    expect(find.text('DISCARD CHANGES?'), findsOneWidget);

    await tester.tap(find.text('DISCARD'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('new-pm-message')), findsNothing);
  });

  testWidgets('Cancel closes a clean modal without confirmation', (
    tester,
  ) async {
    await pumpModal(tester);

    await tester.tap(
      find.byWidgetPredicate(
        (widget) =>
            widget is DialogButton && widget.role == DialogButtonRole.secondary,
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('DISCARD CHANGES?'), findsNothing);
    expect(find.byKey(const ValueKey('new-pm-message')), findsNothing);
  });

  testWidgets('barrier dismissal asks before discarding a draft', (
    tester,
  ) async {
    await pumpModal(tester);
    await enterDirtyText(tester);

    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    expect(find.text('DISCARD CHANGES?'), findsOneWidget);
    await tester.tap(find.text('KEEP'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('new-pm-message')), findsOneWidget);
  });

  testWidgets('discard confirmation does not pop a newer current route', (
    tester,
  ) async {
    final observer = _GuardRouteCapture();
    final store = await KeyValueStore.open();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [keyValueStoreProvider.overrideWithValue(store)],
        child: MaterialApp(
          theme: buildNymThemeData(
            resolveNymColors(
              theme: NymThemeKey.matrix,
              brightness: Brightness.dark,
              solidUi: true,
            ),
          ),
          navigatorObservers: [observer],
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                key: const ValueKey('open-guard-route'),
                onPressed: () => Navigator.of(context).push<void>(
                  MaterialPageRoute<void>(
                    builder: (_) => const _DirtyGuardPage(),
                  ),
                ),
                child: const Text('Open guarded route'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('open-guard-route')));
    await tester.pumpAndSettle();
    final guardRoute = observer.guardRoute!;

    await tester.tap(find.byKey(const ValueKey('request-guard-pop')));
    await tester.pumpAndSettle();
    expect(find.text('DISCARD CHANGES?'), findsOneWidget);

    final confirmationRoute = observer.confirmationRoute!;
    final followupRoute = PageRouteBuilder<void>(
      opaque: false,
      pageBuilder: (_, _, _) => const SizedBox.expand(
        key: ValueKey('followup-route'),
      ),
    );
    tester.state<NavigatorState>(find.byType(Navigator)).push<void>(
      followupRoute,
    );
    await tester.pumpAndSettle();
    expect(guardRoute.isActive, isTrue);
    expect(guardRoute.isCurrent, isFalse);
    expect(find.byKey(const ValueKey('request-guard-pop')), findsOneWidget);

    // Resolve the open confirmation as Discard while a newer route is current.
    tester
        .state<NavigatorState>(find.byType(Navigator))
        .removeRoute(confirmationRoute, const AppDialogResult(confirmed: true));
    await tester.pumpAndSettle();

    expect(guardRoute.isActive, isTrue);
    expect(guardRoute.isCurrent, isFalse);
    expect(followupRoute.isCurrent, isTrue);
    expect(find.byKey(const ValueKey('followup-route')), findsOneWidget);
  });
}

class _GuardRouteCapture extends NavigatorObserver {
  Route<dynamic>? guardRoute;
  Route<dynamic>? confirmationRoute;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPush(route, previousRoute);
    if (route is MaterialPageRoute<void>) guardRoute = route;
    if (route is DialogRoute<AppDialogResult>) confirmationRoute = route;
  }
}

class _DirtyGuardPage extends StatelessWidget {
  const _DirtyGuardPage();

  @override
  Widget build(BuildContext context) => NymDiscardGuard(
    isDirty: () => true,
    child: Scaffold(
      body: TextButton(
        key: const ValueKey('request-guard-pop'),
        onPressed: () => Navigator.of(context).maybePop(),
        child: const Text('Close'),
      ),
    ),
  );
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nym_bar/core/theme/nym_colors.dart';
import 'package:nym_bar/core/theme/nym_theme.dart';
import 'package:nym_bar/features/settings/about_screen.dart';
import 'package:nym_bar/services/storage/key_value_store.dart';
import 'package:nym_bar/state/settings_provider.dart';
import 'package:nym_bar/widgets/chat/message_row.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('About copies only the installed version and build', (tester) async {
    PackageInfo.setMockInitialValues(
      appName: 'kachat',
      packageName: 'com.panchat.nym',
      version: '3.75.545-kachat.16',
      buildNumber: '894',
      buildSignature: 'synthetic-signing-id-not-for-clipboard',
    );
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final clipboard = <Object?>[];
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') clipboard.add(call.arguments);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: buildNymThemeData(
            resolveNymColors(
              theme: NymThemeKey.matrix,
              brightness: Brightness.dark,
              solidUi: true,
            ),
          ),
          home: const Scaffold(body: AboutScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(clipboard, isEmpty);
    final copy = find.byKey(const ValueKey('about-copy-version'));
    await tester.ensureVisible(copy);
    await tester.tap(copy);
    await tester.pumpAndSettle();
    expect(clipboard, [
      {'text': 'kachat v3.75.545-kachat.16+894'},
    ]);
    expect(find.text('Version copied'), findsOneWidget);
    final issues = find.ancestor(
      of: find.text('Report a kachat bug'),
      matching: find.byType(Semantics),
    );
    expect(tester.widgetList<Semantics>(issues).any(
      (widget) => widget.properties.linkUrl?.toString() ==
          'https://github.com/miahke/kachat/issues',
    ), isTrue);
  });

  testWidgets('reduced motion shows new messages without an animation', (tester) async {
    await tester.pumpWidget(
      const MediaQuery(
        data: MediaQueryData(disableAnimations: true),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: MessageBubbleEntrance(self: true, child: Text('new message')),
        ),
      ),
    );
    expect(find.text('new message'), findsOneWidget);
    expect(find.byType(AnimatedBuilder), findsNothing);
    expect(tester.binding.transientCallbackCount, 0);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });

  test('reduce chat motion is persisted and does not request sync', () async {
    SharedPreferences.setMockInitialValues({});
    final store = await KeyValueStore.open();
    final settings = SettingsController(store);
    addTearDown(settings.dispose);
    var syncs = 0;
    settings.onPrefChanged = () => syncs++;
    settings.onSyncedChange = () => syncs++;
    expect(settings.state.reduceChatMotion, isFalse);
    settings.setReduceChatMotion(true);
    await KeyValueStore.settle();
    final reopened = SettingsController(store);
    addTearDown(reopened.dispose);
    expect(reopened.state.reduceChatMotion, isTrue);
    settings.setReduceChatMotion(false);
    await KeyValueStore.settle();
    reopened.resetToDefaults();
    expect(reopened.state.reduceChatMotion, isFalse);
    expect(syncs, 0);
  });
}

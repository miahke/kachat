import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nym_bar/core/theme/nym_colors.dart';
import 'package:nym_bar/core/theme/nym_theme.dart';
import 'package:nym_bar/models/message.dart';
import 'package:nym_bar/models/settings.dart';
import 'package:nym_bar/services/storage/key_value_store.dart';
import 'package:nym_bar/state/app_state.dart';
import 'package:nym_bar/state/settings_provider.dart';
import 'package:nym_bar/widgets/chat/message_row.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('quote flash and clear rebuild only the target row', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final store = await KeyValueStore.open();
    final container = ProviderContainer(
      overrides: [keyValueStoreProvider.overrideWithValue(store)],
    );
    addTearDown(container.dispose);
    final rowIds = ['first', 'target', 'last'];
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: buildNymThemeData(
            resolveNymColors(
              theme: NymThemeKey.matrix,
              brightness: Brightness.dark,
              solidUi: true,
            ),
          ),
          home: Scaffold(
            body: Column(
              children: [
                for (final id in rowIds)
                  MessageRow(
                    message: Message(
                      id: id,
                      author: 'self',
                      pubkey: 'self',
                      isOwn: true,
                      content: id,
                      createdAt: 1700000000,
                    ),
                    settings: const Settings(),
                    reactions: const [],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(MessageRow), findsNWidgets(3));
    final rebuilt = <String>[];
    final previous = debugOnRebuildDirtyWidget;
    addTearDown(() => debugOnRebuildDirtyWidget = previous);
    debugOnRebuildDirtyWidget = (element, builtOnce) {
      previous?.call(element, builtOnce);
      final widget = element.widget;
      if (widget is MessageRow) rebuilt.add(widget.message.id);
    };

    container.read(flashedMessageProvider.notifier).flash('target');
    await tester.pump();
    await tester.pump();
    expect(rebuilt, ['target']);

    rebuilt.clear();
    await tester.pump(const Duration(milliseconds: 1700));
    await tester.pump();
    expect(rebuilt, ['target']);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

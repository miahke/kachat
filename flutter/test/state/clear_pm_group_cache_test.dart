import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nym_bar/services/storage/key_value_store.dart';
import 'package:nym_bar/state/nostr_controller.dart';
import 'package:nym_bar/state/settings_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('private cache clear exposes pending state and rejects duplicates',
      () async {
    SharedPreferences.setMockInitialValues({});
    final store = await KeyValueStore.open();
    final container = ProviderContainer(
      overrides: [keyValueStoreProvider.overrideWithValue(store)],
    );
    addTearDown(container.dispose);
    final controller = container.read(nostrControllerProvider);
    final pending = controller.pmGroupCacheClearPending;
    final transitions = <bool>[];
    void recordPending() => transitions.add(pending.value);
    pending.addListener(recordPending);
    addTearDown(() => pending.removeListener(recordPending));

    final clearing = controller.clearPmGroupCache();
    expect(pending.value, isTrue);
    final firstFailure = expectLater(clearing, throwsA(isA<StateError>()));

    await expectLater(controller.clearPmGroupCache(),
        throwsA(isA<StateError>().having(
          (error) => error.message,
          'message',
          'Private cache clearing is already in progress.',
        )));
    await firstFailure;
    expect(pending.value, isFalse);
    expect(transitions, [true, false]);
  });
}

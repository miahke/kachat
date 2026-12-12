import 'dart:async';

import 'package:nym_bar/core/constants/storage_keys.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nym_bar/features/ai_consent/ai_consent.dart';
import 'package:nym_bar/services/api/api_client.dart';
import 'package:nym_bar/services/storage/key_value_store.dart';
import 'package:nym_bar/state/app_state.dart';
import 'package:nym_bar/state/nostr_controller.dart';
import 'package:nym_bar/state/settings_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'routeToBot drops a consent-delayed send after view A → B → A',
    () async {
      SharedPreferences.setMockInitialValues({StorageKeys.meshEnabled: 'false'});
      final store = await KeyValueStore.open();
      final container = ProviderContainer(
        overrides: [keyValueStoreProvider.overrideWithValue(store)],
      );
      addTearDown(container.dispose);
      addTearDown(() {
        AiConsent.instance
          ..prompter = null
          ..assumeAllowed = false;
      });

      final app = container.read(appStateProvider.notifier);
      final controller = container.read(nostrControllerProvider);
      const original = ChatView.channel('room-a');
      app.switchView(original);

      final prompted = Completer<void>();
      final consent = Completer<bool?>();
      AiConsent.instance
        ..assumeAllowed = false
        ..prompter = () {
          if (!prompted.isCompleted) prompted.complete();
          return consent.future;
        };

      final sending = controller.routeToBot('?ask hello');
      await prompted.future;
      app.switchView(const ChatView.channel('room-b'));
      app.switchView(original);
      consent.complete(true);
      await sending;

      expect(
        container.read(appStateProvider).messages[original.storageKey],
        isNull,
      );
      expect(
        await SharedPreferences.getInstance().then(
          (prefs) => prefs.getString(kAiConsentKey),
        ),
        isNull,
      );
    },
  );

  test(
    'routeToBot drops a consent-delayed send after thread A → B → A',
    () async {
      SharedPreferences.setMockInitialValues({StorageKeys.meshEnabled: 'false'});
      final store = await KeyValueStore.open();
      final container = ProviderContainer(
        overrides: [keyValueStoreProvider.overrideWithValue(store)],
      );
      addTearDown(container.dispose);
      addTearDown(() {
        AiConsent.instance
          ..prompter = null
          ..assumeAllowed = false;
      });

      final app = container.read(appStateProvider.notifier);
      final controller = container.read(nostrControllerProvider);
      const view = ChatView.channel('thread-room');
      app.switchView(view);
      final threads = container.read(activeThreadProvider.notifier);
      const first = ActiveThread(view: view, rootId: 'root-a');
      const second = ActiveThread(view: view, rootId: 'root-b');
      threads.state = first;

      final prompted = Completer<void>();
      final consent = Completer<bool?>();
      AiConsent.instance
        ..assumeAllowed = false
        ..prompter = () {
          if (!prompted.isCompleted) prompted.complete();
          return consent.future;
        };

      final sending = controller.routeToBot('?ask hello');
      await prompted.future;
      threads.state = second;
      threads.state = first;
      consent.complete(true);
      await sending;

      expect(
        container.read(appStateProvider).messages[view.storageKey],
        isNull,
      );
    },
  );

  test(
    'routeToBot drops a consent-delayed send after account teardown',
    () async {
      SharedPreferences.setMockInitialValues({StorageKeys.meshEnabled: 'false'});
      final store = await KeyValueStore.open();
      final container = ProviderContainer(
        overrides: [keyValueStoreProvider.overrideWithValue(store)],
      );
      addTearDown(container.dispose);
      addTearDown(() {
        AiConsent.instance
          ..prompter = null
          ..assumeAllowed = false;
      });

      final app = container.read(appStateProvider.notifier);
      final controller = container.read(nostrControllerProvider);
      app.switchView(const ChatView.channel('same-view'));
      final prompted = Completer<void>();
      final consent = Completer<bool?>();
      AiConsent.instance
        ..assumeAllowed = false
        ..prompter = () {
          if (!prompted.isCompleted) prompted.complete();
          return consent.future;
        };

      final sending = controller.routeToBot('?ask hello');
      await prompted.future;
      await controller.suspendForAccountSwitch(persist: false);
      consent.complete(true);
      await sending;

      expect(container.read(appStateProvider).messages['#same-view'], isNull);
      expect(
        await SharedPreferences.getInstance().then(
          (prefs) => prefs.getString(kAiConsentKey),
        ),
        isNull,
      );
    },
  );

  test(
    'anonymous bot route drops consent delayed sends after account teardown',
    () async {
      SharedPreferences.setMockInitialValues({StorageKeys.meshEnabled: 'false'});
      final store = await KeyValueStore.open();
      final container = ProviderContainer(
        overrides: [keyValueStoreProvider.overrideWithValue(store)],
      );
      addTearDown(container.dispose);
      addTearDown(() {
        AiConsent.instance
          ..prompter = null
          ..assumeAllowed = false;
      });

      final app = container.read(appStateProvider.notifier);
      final controller = container.read(nostrControllerProvider);
      app.switchView(const ChatView.channel('anon-room'));
      final prompted = Completer<void>();
      final consent = Completer<bool?>();
      AiConsent.instance
        ..assumeAllowed = false
        ..prompter = () {
          if (!prompted.isCompleted) prompted.complete();
          return consent.future;
        };

      final sending = controller.sendCurrentPseudonymous('?ask hello');
      await prompted.future;
      await controller.suspendForAccountSwitch(persist: false);
      consent.complete(true);
      expect(await sending, isFalse);
      expect(container.read(appStateProvider).messages['#anon-room'], isNull);
    },
  );

  test('routeToBot keeps a thread send in its captured thread', () async {
    SharedPreferences.setMockInitialValues({StorageKeys.meshEnabled: 'false'});
    final store = await KeyValueStore.open();
    final container = ProviderContainer(
      overrides: [keyValueStoreProvider.overrideWithValue(store)],
    );
    addTearDown(container.dispose);
    addTearDown(() => AiConsent.instance.assumeAllowed = false);

    final app = container.read(appStateProvider.notifier);
    final controller = container.read(nostrControllerProvider);
    const view = ChatView.channel('thread-send');
    app.switchView(view);
    container.read(activeThreadProvider.notifier).state = const ActiveThread(
      view: view,
      rootId: 'thread-root',
    );
    AiConsent.instance.assumeAllowed = true;
    final api = _FailedBotApi();
    controller.apiForTest = api;
    addTearDown(api.dispose);

    await controller.routeToBot('?ask hello');

    final sent = container.read(appStateProvider).messages[view.storageKey]!;
    expect(sent.single.content, '?ask hello');
    expect(sent.single.threadRoot, 'thread-root');
    expect(api.requests, 1);
  });
}

class _FailedBotApi extends ApiClient {
  int requests = 0;

  @override
  Stream<Map<String, dynamic>> botChannelLines(
    Map<String, dynamic> body,
  ) async* {
    requests++;
    yield {'state': 'failed', 'status': 429, 'reason': 'rate'};
  }
}

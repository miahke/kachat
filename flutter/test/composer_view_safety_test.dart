import 'dart:async';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nym_bar/core/theme/nym_colors.dart';
import 'package:nym_bar/core/theme/nym_theme.dart';
import 'package:nym_bar/features/ai_consent/ai_consent.dart';
import 'package:nym_bar/features/dictation/live_dictation.dart';
import 'package:nym_bar/services/nostr/identity_service.dart';
import 'package:nym_bar/services/storage/key_value_store.dart';
import 'package:nym_bar/state/app_state.dart';
import 'package:nym_bar/state/settings_provider.dart';
import 'package:nym_bar/state/nostr_controller.dart';
import 'package:nym_bar/widgets/chat/composer.dart';
import 'package:nym_bar/widgets/chat/composer_format.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeLiveDictation implements LiveDictationHandle {
  FakeLiveDictation(this.onText);
  final void Function(String) onText;
  bool closed = false;
  @override
  Future<bool> start() async => true;
  @override
  Future<void> finish() async => onText('final words');
  @override
  Future<void> close() async {
    closed = true;
  }
}

class FakeController extends NostrController {
  FakeController(super.ref);
  final testIdentity = Identity(
    pubkey: 'a' * 64,
    privkey: null,
    nym: 'tester',
    loginMethod: 'nsec',
  );
  final uploads = <Completer<String?>>[];
  final sent = <String>[];
  final sentAnon = <String>[];
  final sharedFiles = <String>[];
  @override
  Identity? get identity => testIdentity;
  @override
  bool needsAiConsent(String text) => true;
  @override
  Future<void> sendCurrent(String text) async => sent.add(text);
  @override
  Future<bool> sendCurrentPseudonymous(String text) async {
    sentAnon.add(text);
    return true;
  }

  @override
  Future<void> shareP2PFile({
    required Uint8List bytes,
    required String name,
    required String type,
  }) async {
    sharedFiles.add(name);
  }

  @override
  Future<String?> uploadImage(
    Uint8List bytes, {
    required String contentType,
    void Function(double)? onProgress,
  }) {
    final c = Completer<String?>();
    uploads.add(c);
    return c.future;
  }
}

Future<ProviderContainer> _mountComposer(
  WidgetTester tester, {
  required FakeController Function(Ref ref) makeController,
}) async {
  SharedPreferences.setMockInitialValues({});
  final store = await KeyValueStore.open();
  final container = ProviderContainer(
    overrides: [
      keyValueStoreProvider.overrideWithValue(store),
      nostrControllerProvider.overrideWith((ref) => makeController(ref)),
    ],
  );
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
        home: const Scaffold(body: Composer(compact: false)),
      ),
    ),
  );
  await tester.pump();
  return container;
}

void main() {
  testWidgets('anon send consent is cancelled by A to B to A switch', (
    tester,
  ) async {
    late FakeController controller;
    final container = await _mountComposer(
      tester,
      makeController: (ref) => controller = FakeController(ref),
    );
    addTearDown(container.dispose);
    addTearDown(() => AiConsent.instance.prompter = null);
    final dynamic state = tester.state(find.byType(Composer));
    final original = container.read(appStateProvider).view;
    final consent = Completer<bool?>();
    var prompted = false;
    AiConsent.instance.prompter = () {
      prompted = true;
      return consent.future;
    };
    state.debugSetDraft('private message');
    final Future<void> sending = state.debugSendAnon();
    await tester.pump();
    expect(prompted, isTrue);
    container
        .read(appStateProvider.notifier)
        .switchView(const ChatView.channel('other'));
    container.read(appStateProvider.notifier).switchView(original);
    await tester.pump();
    consent.complete(true);
    await sending;
    expect(controller.sentAnon, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('file picker result is discarded after A to B to A switch', (
    tester,
  ) async {
    late FakeController controller;
    final container = await _mountComposer(
      tester,
      makeController: (ref) => controller = FakeController(ref),
    );
    addTearDown(container.dispose);
    final dynamic state = tester.state(find.byType(Composer));
    final original = container.read(appStateProvider).view;
    final picker = Completer<FilePickerResult?>();
    final Future<void> picking = state.debugPickAndShareFile(
      () => picker.future,
    );
    await tester.pump();
    container
        .read(appStateProvider.notifier)
        .switchView(const ChatView.channel('other'));
    container.read(appStateProvider.notifier).switchView(original);
    picker.complete(
      FilePickerResult([
        PlatformFile(
          name: 'private.pdf',
          size: 3,
          bytes: Uint8List.fromList([1, 2, 3]),
        ),
      ]),
    );
    await picking;
    expect(controller.sharedFiles, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('file picker result is shared when the chat stays current', (
    tester,
  ) async {
    late FakeController controller;
    final container = await _mountComposer(
      tester,
      makeController: (ref) => controller = FakeController(ref),
    );
    addTearDown(container.dispose);
    final dynamic state = tester.state(find.byType(Composer));
    await state.debugPickAndShareFile(
      () async => FilePickerResult([
        PlatformFile(
          name: 'shared.pdf',
          size: 3,
          bytes: Uint8List.fromList([1, 2, 3]),
        ),
      ]),
    );
    expect(controller.sharedFiles, ['shared.pdf']);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('switching away and back rejects late uploads and consent', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final store = await KeyValueStore.open();
    late FakeController controller;
    final container = ProviderContainer(
      overrides: [
        keyValueStoreProvider.overrideWithValue(store),
        nostrControllerProvider.overrideWith(
          (ref) => controller = FakeController(ref),
        ),
      ],
    );
    addTearDown(container.dispose);
    addTearDown(() => AiConsent.instance.prompter = null);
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
          home: const Scaffold(body: Composer(compact: false)),
        ),
      ),
    );
    await tester.pump();
    final dynamic state = tester.state(find.byType(Composer));
    final original = container.read(appStateProvider).view;
    final attachment = ComposerAttachment(
      id: 1,
      isVideo: true,
      contentType: 'video/mp4',
      bytes: Uint8List.fromList([1, 2]),
    );
    final hosted = ComposerAttachment(
      id: 2,
      isVideo: false,
      contentType: 'image/gif',
      status: ComposerAttachmentStatus.done,
      url: 'https://example.org/gif',
      hosted: true,
    );
    state.debugAddAttachment(hosted);
    expect(state.attachmentUrls, ['https://example.org/gif']);
    container.read(appStateProvider.notifier).switchView(original);
    expect(state.attachmentUrls, ['https://example.org/gif']);
    state.debugAddAttachment(attachment);
    final Future<void> uploading = state.debugUploadAttachment(attachment);
    await tester.pump();
    expect(controller.uploads, hasLength(1));
    container
        .read(appStateProvider.notifier)
        .switchView(const ChatView.channel('other'));
    await tester.pump();
    expect((state.attachmentUrls as List), isEmpty);
    container.read(appStateProvider.notifier).switchView(original);
    await tester.pump();
    controller.uploads.single.complete('https://example.org/old');
    await uploading;
    expect((state.attachmentUrls as List), isEmpty);
    expect(attachment.url, isEmpty);

    final consent = Completer<bool?>();
    var prompted = false;
    AiConsent.instance.prompter = () {
      prompted = true;
      return consent.future;
    };
    state.debugSetDraft('private message');
    final Future<void> sending = state.debugSend();
    await tester.pump();
    expect(prompted, isTrue);
    container
        .read(appStateProvider.notifier)
        .switchView(const ChatView.channel('other'));
    container.read(appStateProvider.notifier).switchView(original);
    await tester.pump();
    consent.complete(true);
    await sending;
    expect(controller.sent, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'offline dictation inserts an editable draft and never sends it',
    (tester) async {
      late FakeController controller;
      final container = await _mountComposer(
        tester,
        makeController: (ref) => controller = FakeController(ref),
      );
      addTearDown(container.dispose);
      final dynamic state = tester.state(find.byType(Composer));
      state.debugSetDraft('before');
      await state.debugDictation(() async => 'private words');
      expect(state.debugDraftText, 'before private words');
      expect(controller.sent, isEmpty);
      expect(controller.sentAnon, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'offline dictation result is discarded after A to B to A switch',
    (tester) async {
      late FakeController controller;
      final container = await _mountComposer(
        tester,
        makeController: (ref) => controller = FakeController(ref),
      );
      addTearDown(container.dispose);
      final dynamic state = tester.state(find.byType(Composer));
      final original = container.read(appStateProvider).view;
      final speech = Completer<String?>();
      final Future<void> recognizing = state.debugDictation(
        () => speech.future,
      );
      await tester.pump();
      container
          .read(appStateProvider.notifier)
          .switchView(const ChatView.channel('other'));
      container.read(appStateProvider.notifier).switchView(original);
      await tester.pump();
      speech.complete('only from stale recording');
      await recognizing;
      expect(
        state.debugDraftText,
        isNot(contains('only from stale recording')),
      );
      expect(controller.sent, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets('live dictation revises the message field without sending', (
    tester,
  ) async {
    late FakeController controller;
    final container = await _mountComposer(
      tester,
      makeController: (ref) => controller = FakeController(ref),
    );
    addTearDown(container.dispose);
    final dynamic state = tester.state(find.byType(Composer));
    state.debugSetDraft('before');
    late FakeLiveDictation fake;
    await state.debugStartLiveDictation(
      ({
        required String language,
        required void Function(String) onText,
        required void Function() onLimit,
        required void Function() onFailure,
      }) => fake = FakeLiveDictation(onText),
    );
    fake.onText('first');
    expect(state.debugDraftText, 'before first');
    fake.onText('first revision');
    expect(state.debugDraftText, 'before first revision');
    await state.debugSend();
    await state.debugSendAnon();
    expect(controller.sent, isEmpty);
    expect(controller.sentAnon, isEmpty);
    await state.debugFinishLiveDictation();
    expect(state.debugDraftText, 'before final words');
    expect(fake.closed, isTrue);
    expect(controller.sent, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'live dictation ignores stale callbacks after view changes and edits',
    (tester) async {
      final container = await _mountComposer(
        tester,
        makeController: (ref) => FakeController(ref),
      );
      addTearDown(container.dispose);
      final dynamic state = tester.state(find.byType(Composer));
      final original = container.read(appStateProvider).view;
      late FakeLiveDictation fake;
      LiveDictationHandle factory({
        required String language,
        required void Function(String) onText,
        required void Function() onLimit,
        required void Function() onFailure,
      }) => fake = FakeLiveDictation(onText);
      await state.debugStartLiveDictation(factory);
      fake.onText('one');
      container
          .read(appStateProvider.notifier)
          .switchView(const ChatView.channel('other'));
      container.read(appStateProvider.notifier).switchView(original);
      await tester.pump();
      fake.onText('stale words');
      expect(state.debugDraftText, isNot(contains('stale words')));
      expect(fake.closed, isTrue);
      await state.debugStartLiveDictation(factory);
      state.debugSetDraft('manual revision');
      fake.onText('not allowed to overwrite');
      expect(state.debugDraftText, 'manual revision');
      expect(fake.closed, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}

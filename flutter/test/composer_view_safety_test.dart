import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nym_bar/core/theme/nym_colors.dart';
import 'package:nym_bar/core/theme/nym_theme.dart';
import 'package:nym_bar/features/ai_consent/ai_consent.dart';
import 'package:nym_bar/services/storage/key_value_store.dart';
import 'package:nym_bar/state/app_state.dart';
import 'package:nym_bar/state/settings_provider.dart';
import 'package:nym_bar/state/nostr_controller.dart';
import 'package:nym_bar/widgets/chat/composer.dart';
import 'package:nym_bar/widgets/chat/composer_format.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeController extends NostrController {
  FakeController(super.ref);
  final uploads = <Completer<String?>>[];
  final sent = <String>[];
  @override
  bool needsAiConsent(String text) => true;
  @override
  Future<void> sendCurrent(String text) async => sent.add(text);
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

void main() {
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
}

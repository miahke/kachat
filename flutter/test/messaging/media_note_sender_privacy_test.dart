import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nym_bar/features/i18n/i18n.dart';
import 'package:nym_bar/features/media_notes/media_note_sender.dart';
import 'package:nym_bar/features/media_notes/voice_recorder.dart';
import 'package:nym_bar/state/app_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('unreadable recording hides its path and exception details', () async {
    const privatePath =
        '/data/user/0/com.example.kachat/cache/PRIVATE-recording.m4a';
    const privateDetail = 'Permission denied for PRIVATE-recording.m4a';
    final logs = <String>[];
    final notices = <String>[];
    final previousDebugPrint = debugPrint;
    debugPrint = (message, {wrapWidth}) => logs.add(message ?? '');

    try {
      final sender = MediaNoteSender(
        upload: (_, _) async => null,
        sendContent: (_, _) async {},
        sendMesh: (_, _, _, _) async => null,
        notice: (text, {bool _ = false}) => notices.add(text),
        readFile: (_) async => throw const FileSystemException(
          privateDetail,
          privatePath,
        ),
      );

      final sent = await sender.sendRecording(
        path: privatePath,
        kind: 'voice',
        mime: 'audio/mp4',
        target: const ChatView.channel('test'),
        route: 'online',
      );

      expect(sent, isFalse);
      expect(logs.join('\n'), isNot(contains(privatePath)));
      expect(logs.join('\n'), isNot(contains(privateDetail)));
      expect(
        notices,
        [tr("Couldn't open the recording. Please record it again.")],
      );
      expect(notices.join('\n'), isNot(contains(privatePath)));
      expect(notices.join('\n'), isNot(contains(privateDetail)));
    } finally {
      debugPrint = previousDebugPrint;
    }
  });

  test('read failures never expose an exception supplied as a recording error',
      () async {
    const privatePath =
        '/data/user/0/com.example.kachat/cache/PRIVATE-recording.m4a';
    const privateReason = 'PRIVATE_ACCOUNT_NAME and $privatePath';
    final logs = <String>[];
    final notices = <String>[];
    final previousDebugPrint = debugPrint;
    debugPrint = (message, {wrapWidth}) => logs.add(message ?? '');

    try {
      final sender = MediaNoteSender(
        upload: (_, _) async => null,
        sendContent: (_, _) async {},
        sendMesh: (_, _, _, _) async => null,
        notice: (text, {bool _ = false}) => notices.add(text),
        readFile: (_) async => throw const VoiceRecordingFailure(privateReason),
      );

      final sent = await sender.sendRecording(
        path: privatePath,
        kind: 'voice',
        mime: 'audio/mp4',
        target: const ChatView.channel('test'),
        route: 'online',
      );

      expect(sent, isFalse);
      expect(logs.join('\n'), isNot(contains(privatePath)));
      expect(logs.join('\n'), isNot(contains(privateReason)));
      expect(
        notices,
        [tr("Couldn't open the recording. Please record it again.")],
      );
      expect(notices.join('\n'), isNot(contains(privatePath)));
      expect(notices.join('\n'), isNot(contains(privateReason)));
    } finally {
      debugPrint = previousDebugPrint;
    }
  });
}

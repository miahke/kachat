import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nym_bar/features/dictation/draft_insert.dart';
import 'package:nym_bar/features/dictation/live_tinyasr.dart';
import 'package:nym_bar/features/dictation/tinyasr_native.dart';

void main() {
  test('dictation preserves the draft and inserts at caret', () {
    final current = const TextEditingValue(
      text: 'Hello world',
      selection: TextSelection.collapsed(offset: 5),
    );
    final inserted = insertDictationDraft(current, 'quietly');
    expect(inserted.text, 'Hello quietly world');
    expect(inserted.selection.baseOffset, 13);
  });
  test('dictation never replaces a selected draft or changes empty result', () {
    const current = TextEditingValue(
      text: 'existing',
      selection: TextSelection(baseOffset: 0, extentOffset: 8),
    );
    expect(insertDictationDraft(current, '').text, 'existing');
    expect(insertDictationDraft(current, 'new').text, 'existing new');
  });
  test('TinyASR words keep joined punctuation and ordinary spaces', () {
    final buf = StringBuffer();
    appendTinyAsrWords(buf, [
      {'text': 'Hello'},
      {'text': ',', 'join': true},
    ]);
    appendTinyAsrWords(buf, [
      {'text': 'world'},
      {'text': '!', 'join': true},
    ]);
    expect(buf.toString(), 'Hello, world!');
    expect(() => appendTinyAsrWords(buf, {'text': 'bad'}), throwsStateError);
  });
  test('invalid PCM never invokes the native recognizer', () {
    expect(
      () => recognizeTinyAsr(
        modelPath: '',
        vadPath: '',
        language: 'ru',
        pcm: Uint8List(3),
      ),
      throwsArgumentError,
    );
    expect(
      () => recognizeTinyAsr(
        modelPath: '',
        vadPath: '',
        language: 'fr',
        pcm: Uint8List(2),
      ),
      throwsArgumentError,
    );
    expect(
      () => recognizeTinyAsr(
        modelPath: '',
        vadPath: '',
        language: 'ru',
        pcm: Uint8List(dictationMaxBytes + 2),
      ),
      throwsArgumentError,
    );
  });
  test('live partials replace previous hypotheses and preserve commits', () {
    final t = LiveTranscript();
    expect(
      t.apply('[{"type":"partial","open":[{"text":"Прив"}],"tail":[]}]'),
      'Прив',
    );
    expect(
      t.apply(
        '[{"type":"partial","open":[{"text":"Привет"}],"tail":[{"text":"мир"}]}]',
      ),
      'Привет мир',
    );
    expect(
      t.apply(
        '[{"type":"commit","words":[{"text":"Привет"},{"text":",","join":true}]},{"type":"partial","open":[{"text":"мир"}],"tail":[]}]',
      ),
      'Привет, мир',
    );
    expect(
      t.apply('[{"type":"commit","words":[{"text":"мир!"}]}]'),
      'Привет, мир!',
    );
    expect(t.apply('[]'), 'Привет, мир!');
    expect(t.apply('[{"type":"replace","words":[{"text":"Итог"}]}]'), 'Итог');
  });
  final env = Platform.environment;
  final native = env['KACHAT_TINYASR_HOST_LIB'];
  test(
    'real TinyASR recognizes synthetic speech entirely locally',
    () {
      final words = recognizeTinyAsr(
        libraryPath: native!,
        modelPath: env['KACHAT_TINYASR_TEST_MODEL']!,
        vadPath: env['KACHAT_TINYASR_TEST_VAD']!,
        language: 'en',
        pcm: File(env['KACHAT_TINYASR_TEST_PCM']!).readAsBytesSync(),
      );
      expect(words.toLowerCase(), contains('hello'));
      expect(words.toLowerCase(), contains('speech'));
    },
    skip: native == null
        ? 'Set host model fixtures for actual native inference.'
        : false,
  );

  final russian = env['KACHAT_TINYASR_TEST_RU_PCM'];
  test(
    'real TinyASR recognizes Russian FLEURS speech locally',
    () {
      final words = recognizeTinyAsr(
        libraryPath: native!,
        modelPath: env['KACHAT_TINYASR_TEST_MODEL']!,
        vadPath: env['KACHAT_TINYASR_TEST_VAD']!,
        language: 'ru',
        pcm: File(russian!).readAsBytesSync(),
      );
      expect(words.toLowerCase(), contains('темноте'));
      expect(words.toLowerCase(), contains('добычу'));
    },
    skip: native == null || russian == null
        ? 'Set optional Russian FLEURS fixture.'
        : false,
  );
  test(
    'real TinyASR emits live partial text before finish',
    () {
      final recognizer = NativeLiveTinyAsr(
        libraryPath: native!,
        modelPath: env['KACHAT_TINYASR_TEST_MODEL']!,
        vadPath: env['KACHAT_TINYASR_TEST_VAD']!,
        language: 'ru',
      );
      try {
        final pcm = File(russian!).readAsBytesSync();
        var live = '';
        for (var start = 0; start < pcm.length; start += 10240) {
          live = recognizer.push(
            Uint8List.sublistView(
              pcm,
              start,
              (start + 10240).clamp(0, pcm.length).toInt(),
            ),
          );
        }
        expect(live, isNotEmpty);
        final result = recognizer.finish().toLowerCase();
        expect(result, contains('темноте'));
        expect(result, contains('добычу'));
      } finally {
        recognizer.close();
      }
    },
    skip: native == null || russian == null
        ? 'Set optional Russian FLEURS fixture.'
        : false,
  );
}

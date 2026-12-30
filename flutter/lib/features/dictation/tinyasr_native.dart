// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

const int dictationSampleRate = 16000;
const int dictationMaxSeconds = 60;
const int dictationMaxBytes = dictationSampleRate * dictationMaxSeconds * 2;
const dictationLanguages = {
  'ru': 'Русский',
  'en': 'English',
  'uk': 'Українська',
};

/// The pinned library's C API v10. This is intentionally a local-only FFI path:
/// no platform speech recognizer, API, authentication, or network fallback.
String recognizeTinyAsr({
  required String modelPath,
  required String vadPath,
  required String language,
  required Uint8List pcm,
  String libraryPath = 'libtinyasr.so',
}) {
  if (!dictationLanguages.containsKey(language) ||
      pcm.isEmpty ||
      pcm.length.isOdd ||
      pcm.length > dictationMaxBytes) {
    throw ArgumentError('Invalid dictation audio or language');
  }
  final lib = DynamicLibrary.open(libraryPath);
  final version = lib.lookupFunction<Uint32 Function(), int Function()>(
    'tinyasr_version',
  );
  if (version() != 10) throw StateError('Unsupported TinyASR API');
  final load = lib
      .lookupFunction<
        Pointer<Void> Function(
          Pointer<Utf8>,
          Pointer<Utf8>,
          Pointer<Utf8>,
          IntPtr,
        ),
        Pointer<Void> Function(Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>, int)
      >('tinyasr_load_file');
  final modelFree = lib
      .lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >('tinyasr_free');
  final setThreads = lib
      .lookupFunction<
        Void Function(Pointer<Void>, Uint32),
        void Function(Pointer<Void>, int)
      >('tinyasr_set_threads');
  final fileNew = lib
      .lookupFunction<
        Pointer<Void> Function(
          Pointer<Void>,
          Pointer<Utf8>,
          Uint32,
          Pointer<Utf8>,
          IntPtr,
        ),
        Pointer<Void> Function(
          Pointer<Void>,
          Pointer<Utf8>,
          int,
          Pointer<Utf8>,
          int,
        )
      >('tinyasr_file_new');
  final filePush = lib
      .lookupFunction<
        Void Function(Pointer<Void>, Pointer<Float>, IntPtr),
        void Function(Pointer<Void>, Pointer<Float>, int)
      >('tinyasr_file_push');
  final fileFinish = lib
      .lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >('tinyasr_file_finish');
  final fileNext = lib
      .lookupFunction<
        Pointer<Utf8> Function(Pointer<Void>),
        Pointer<Utf8> Function(Pointer<Void>)
      >('tinyasr_file_next');
  final fileFree = lib
      .lookupFunction<
        Void Function(Pointer<Void>),
        void Function(Pointer<Void>)
      >('tinyasr_file_free');
  final asr = modelPath.toNativeUtf8();
  final vad = vadPath.toNativeUtf8();
  final lang = language.toNativeUtf8();
  final err = calloc<Uint8>(512).cast<Utf8>();
  final samples = calloc<Float>(dictationSampleRate);
  Pointer<Void> model = nullptr;
  Pointer<Void> file = nullptr;
  final result = StringBuffer();
  void drain() {
    while (true) {
      final next = fileNext(file);
      if (next == nullptr) return;
      // The C library owns the returned buffer until its next call.
      appendTinyAsrWords(result, jsonDecode(next.toDartString()));
      if (result.length > 20000) throw StateError('Dictation result too long');
    }
  }

  try {
    model = load(asr, vad, err, 512);
    if (model == nullptr) throw StateError('Could not load TinyASR model');
    setThreads(model, 2);
    file = fileNew(model, lang, 4, err, 512);
    if (file == nullptr) throw StateError('Could not initialize TinyASR');
    final bytes = ByteData.sublistView(pcm);
    final count = pcm.length ~/ 2;
    for (var offset = 0; offset < count; offset += dictationSampleRate) {
      final n = (count - offset).clamp(0, dictationSampleRate).toInt();
      for (var i = 0; i < n; i++) {
        samples[i] = bytes.getInt16((offset + i) * 2, Endian.little) / 32768.0;
      }
      filePush(file, samples, n);
      drain();
    }
    fileFinish(file);
    drain();
    return result.toString().trim();
  } finally {
    if (file != nullptr) fileFree(file);
    if (model != nullptr) modelFree(model);
    calloc.free(samples);
    calloc.free(err);
    malloc.free(lang);
    malloc.free(vad);
    malloc.free(asr);
  }
}

/// Word joining is part of the upstream API; retain attached punctuation.
void appendTinyAsrWords(StringBuffer output, Object? words) {
  if (words is! List) throw StateError('Malformed dictation response');
  for (final item in words) {
    if (item is! Map || item['text'] is! String) {
      throw StateError('Malformed dictation word');
    }
    final text = item['text'] as String;
    if (text.isEmpty) continue;
    if (output.isNotEmpty && item['join'] != true) output.write(' ');
    output.write(text);
  }
}

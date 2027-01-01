// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'tinyasr_native.dart';

/// The v10 live session emits a stable prefix and a replaceable hypothesis.
/// Never append successive partials: they may revise earlier words.
class LiveTranscript {
  List<Object?> _committed = [];
  List<Object?> _partial = [];

  String apply(String json) {
    final events = jsonDecode(json);
    if (events is! List) throw StateError('Invalid ASR events');
    for (final event in events) {
      if (event is! Map) throw StateError('Invalid ASR event');
      switch (event['type']) {
        case 'commit':
          _committed.addAll(_words(event['words']));
          _partial = [];
        case 'replace':
          _committed = _words(event['words']);
          _partial = [];
        case 'partial':
          _partial = [..._words(event['open']), ..._words(event['tail'])];
        case 'eou':
          break;
        default:
          throw StateError('Unexpected ASR event');
      }
    }
    final text = StringBuffer();
    appendTinyAsrWords(text, _committed);
    appendTinyAsrWords(text, _partial);
    if (text.length > 20000) throw StateError('Dictation result too long');
    return text.toString().trim();
  }

  List<Object?> _words(Object? words) {
    if (words is! List) throw StateError('Invalid ASR words');
    return List<Object?>.of(words);
  }
}

typedef _Clock = Double Function();

/// Owned and called exclusively by a worker isolate. Model and session are
/// loaded once on explicit dictation start and freed even on cancellation.
class NativeLiveTinyAsr {
  NativeLiveTinyAsr({
    required String modelPath,
    required String vadPath,
    required String language,
    String libraryPath = 'libtinyasr.so',
  }) : _lib = DynamicLibrary.open(libraryPath) {
    if (!dictationLanguages.containsKey(language)) {
      throw ArgumentError('Invalid dictation language');
    }
    final version = _lib.lookupFunction<Uint32 Function(), int Function()>(
      'tinyasr_version',
    );
    if (version() != 10) throw StateError('Unsupported TinyASR API');
    final load = _lib
        .lookupFunction<
          Pointer<Void> Function(
            Pointer<Utf8>,
            Pointer<Utf8>,
            Pointer<Utf8>,
            IntPtr,
          ),
          Pointer<Void> Function(
            Pointer<Utf8>,
            Pointer<Utf8>,
            Pointer<Utf8>,
            int,
          )
        >('tinyasr_load_file');
    _freeModel = _lib
        .lookupFunction<
          Void Function(Pointer<Void>),
          void Function(Pointer<Void>)
        >('tinyasr_free');
    _freeSession = _lib
        .lookupFunction<
          Void Function(Pointer<Void>),
          void Function(Pointer<Void>)
        >('tinyasr_session_free');
    final threads = _lib
        .lookupFunction<
          Void Function(Pointer<Void>, Uint32),
          void Function(Pointer<Void>, int)
        >('tinyasr_set_threads');
    final open = _lib
        .lookupFunction<
          Pointer<Void> Function(
            Pointer<Void>,
            Pointer<Utf8>,
            Pointer<NativeFunction<_Clock>>,
            Uint32,
            Int32,
            Pointer<Utf8>,
            IntPtr,
          ),
          Pointer<Void> Function(
            Pointer<Void>,
            Pointer<Utf8>,
            Pointer<NativeFunction<_Clock>>,
            int,
            int,
            Pointer<Utf8>,
            int,
          )
        >('tinyasr_session_new');
    _push = _lib
        .lookupFunction<
          Pointer<Utf8> Function(Pointer<Void>, Pointer<Float>, IntPtr),
          Pointer<Utf8> Function(Pointer<Void>, Pointer<Float>, int)
        >('tinyasr_session_push');
    _finish = _lib
        .lookupFunction<
          Pointer<Utf8> Function(Pointer<Void>),
          Pointer<Utf8> Function(Pointer<Void>)
        >('tinyasr_session_finish');
    final asr = modelPath.toNativeUtf8();
    final vad = vadPath.toNativeUtf8();
    final lang = language.toNativeUtf8();
    final err = calloc<Uint8>(512).cast<Utf8>();
    try {
      _model = load(asr, vad, err, 512);
      if (_model == nullptr) throw StateError('Could not load TinyASR model');
      threads(_model, 2);
      _session = open(_model, lang, nullptr, 4, 0, err, 512);
      if (_session == nullptr) {
        throw StateError('Could not initialize live TinyASR');
      }
      _samples = calloc<Float>(dictationSampleRate);
    } catch (_) {
      close();
      rethrow;
    } finally {
      calloc.free(err);
      malloc.free(asr);
      malloc.free(vad);
      malloc.free(lang);
    }
  }

  final DynamicLibrary _lib;
  late final void Function(Pointer<Void>) _freeModel;
  late final void Function(Pointer<Void>) _freeSession;
  late final Pointer<Utf8> Function(Pointer<Void>, Pointer<Float>, int) _push;
  late final Pointer<Utf8> Function(Pointer<Void>) _finish;
  Pointer<Void> _model = nullptr;
  Pointer<Void> _session = nullptr;
  Pointer<Float> _samples = nullptr;
  final _transcript = LiveTranscript();
  bool _finished = false;
  String _text = '';

  String push(Uint8List pcm) {
    if (_finished ||
        _session == nullptr ||
        pcm.length.isOdd ||
        pcm.length > dictationSampleRate * 2) {
      throw ArgumentError('Invalid live PCM');
    }
    final bytes = ByteData.sublistView(pcm);
    final count = pcm.length ~/ 2;
    for (var i = 0; i < count; i++) {
      _samples[i] = bytes.getInt16(i * 2, Endian.little) / 32768.0;
    }
    try {
      return _read(_push(_session, _samples, count));
    } finally {
      _samples.asTypedList(count).fillRange(0, count, 0.0);
    }
  }

  String finish() {
    if (_session == nullptr || _finished) throw StateError('No live ASR');
    _finished = true;
    return _read(_finish(_session));
  }

  String _read(Pointer<Utf8> result) {
    if (result != nullptr) _text = _transcript.apply(result.toDartString());
    return _text;
  }

  void close() {
    if (_session != nullptr) _freeSession(_session);
    if (_model != nullptr) _freeModel(_model);
    if (_samples != nullptr) calloc.free(_samples);
    _session = nullptr;
    _model = nullptr;
    _samples = nullptr;
  }
}

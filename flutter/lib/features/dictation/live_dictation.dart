// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'dictation_service.dart';
import 'live_tinyasr.dart';
import 'tinyasr_native.dart';

/// One explicitly initiated foreground dictation. The microphone is never
/// started at app launch or while the app is in the background. PCM lives in
/// memory only; the worker's input is bounded by the existing 60-second cap.
abstract interface class LiveDictationHandle {
  Future<bool> start();
  Future<void> finish();
  Future<void> close();
}

typedef LiveDictationFactory = LiveDictationHandle Function({
  required String language,
  required void Function(String) onText,
  required void Function() onLimit,
  required void Function() onFailure,
});

class LiveDictation implements LiveDictationHandle {
  LiveDictation({
    required this.language,
    required this.onText,
    required this.onLimit,
    required this.onFailure,
  });
  final String language;
  final void Function(String) onText;
  final void Function() onLimit;
  final void Function() onFailure;
  final _capture = LocalDictationCapture();
  final _batch = BytesBuilder(copy: true);
  final _ready = Completer<bool>();
  final _done = Completer<bool>();
  ReceivePort? _events;
  SendPort? _commands;
  bool _closed = false;
  bool _capturing = false;
  bool _finishing = false;
  final _exited = Completer<void>();
  bool _workerStarted = false;
  Future<void>? _closing;

  @override
  Future<bool> start() async {
    try {
      final model = await OfflineDictationModel.prepare();
      if (_closed) return false;
      final events = _events = ReceivePort();
      events.listen(_event);
      _workerStarted = true;
      await Isolate.spawn(
        _recognize,
        (events.sendPort, model.asr, model.vad, language),
        onExit: events.sendPort,
        onError: events.sendPort,
      );
      if (!await _ready.future || _closed) return false;
      _capturing = await _capture.start(
        onLimit: () => scheduleMicrotask(onLimit),
        onPcm: _feed,
      );
      return _capturing && !_closed;
    } catch (_) {
      // Spawn may fail before a worker can send an exit notification.
      if (_commands == null && !_ready.isCompleted) {
        _ready.complete(false);
        _done.complete(false);
        _events?.close();
        if (!_exited.isCompleted) _exited.complete();
      }
      await close();
      rethrow;
    }
  }

  void _event(dynamic message) {
    if (message is SendPort) {
      _commands = message;
      if (!_ready.isCompleted) _ready.complete(!_closed);
      if (_closed) message.send('close');
      return;
    }
    if (message is String) {
      if (!_closed) onText(message);
      return;
    }
    if (message == true) {
      if (!_done.isCompleted) _done.complete(true);
      return;
    }
    // Worker termination or uncaught exception; no raw audio or native error
    // strings leave this component. Closing is idempotent.
    if (!_ready.isCompleted) _ready.complete(false);
    if (!_done.isCompleted) _done.complete(false);
    // onError is followed by onExit. Wait for the latter before releasing
    // the UI's closing guard, so a new worker cannot overlap this one.
    if (message == null) {
      _events?.close();
      if (!_exited.isCompleted) _exited.complete();
    }
    if (!_closed && !_finishing) onFailure();
  }

  void _feed(Uint8List chunk) {
    if (_closed || _finishing) return;
    _batch.add(chunk);
    if (_batch.length >= 8192 && _batch.length.isEven) _flush();
  }

  void _flush() {
    final bytes = _batch.takeBytes();
    try {
      if (bytes.isNotEmpty) {
        if (bytes.length.isOdd) throw StateError('Incomplete PCM16 sample');
        _commands?.send(TransferableTypedData.fromList([bytes]));
      }
    } finally {
      bytes.fillRange(0, bytes.length, 0);
    }
  }

  @override
  Future<void> finish() async {
    if (_closed || !_capturing || _finishing) return;
    _finishing = true;
    try {
      final audio = await _capture.stop();
      audio.fillRange(0, audio.length, 0);
      if (_closed) return;
      _flush();
      _commands?.send('finish');
      if (!await _done.future && !_closed) throw StateError('Live ASR failed');
    } finally {
      await close();
    }
  }

  @override
  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    _closed = true;
    final remaining = _batch.takeBytes();
    remaining.fillRange(0, remaining.length, 0);
    _commands?.send('close');
    if (!_workerStarted && _events == null) {
      if (!_ready.isCompleted) _ready.complete(false);
      if (!_done.isCompleted) _done.complete(false);
    }
    await _capture.close();
    if (_workerStarted) await _exited.future;
    // A worker still loading receives 'close' as soon as its port arrives.
    // Do not kill an isolate while it holds native FFI allocations.
  }
}

Future<void> _recognize((SendPort, String, String, String) args) async {
  final (reply, model, vad, language) = args;
  final input = ReceivePort();
  NativeLiveTinyAsr? recognizer;
  try {
    recognizer = NativeLiveTinyAsr(
      modelPath: model,
      vadPath: vad,
      language: language,
    );
    reply.send(input.sendPort);
    await for (final command in input) {
      if (command == 'close') break;
      if (command == 'finish') {
        reply.send(recognizer.finish());
        reply.send(true);
        break;
      }
      if (command is! TransferableTypedData) {
        throw StateError('Invalid ASR command');
      }
      final bytes = command.materialize().asUint8List();
      try {
        String? text;
        for (
          var start = 0;
          start < bytes.length;
          start += dictationSampleRate * 2
        ) {
          final end = (start + dictationSampleRate * 2)
              .clamp(0, bytes.length)
              .toInt();
          text = recognizer.push(Uint8List.sublistView(bytes, start, end));
        }
        if (text != null) reply.send(text);
      } finally {
        bytes.fillRange(0, bytes.length, 0);
      }
    }
  } finally {
    input.close();
    recognizer?.close();
  }
}

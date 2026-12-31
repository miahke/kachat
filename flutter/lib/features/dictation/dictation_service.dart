// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import 'tinyasr_native.dart';

/// These files are model data, not recordings or user information.
const _modelAssets = {
  'en-ru-uk.tzf.gz': (
    name: 'en-ru-uk.tzf',
    compressed:
        '5215d4e6c90b9c119f1267862d83833ba5b6ea9c28c5df4ebefe4265e26f2f53',
    decoded: '78ab8bfdf294829dcc804ec9403283bb9ce4e69483ea59812c49ea5934b7ee69',
  ),
  'silero_vad.onnx.gz': (
    name: 'silero_vad.onnx',
    compressed:
        '4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13',
    decoded: 'f6f4407b41e05e277e7f5cfd9b9ae957b1dfe763c6076a934734c0b448e09b31',
  ),
};

/// No network requests: unpack the versioned, SHA-256-pinned assets bundled
/// in the signed APK. Temporary and persistent files contain only model data.
class OfflineDictationModel {
  static Future<({String asr, String vad})>? _preparing;

  static Future<({String asr, String vad})> prepare() async {
    final pending = _preparing;
    if (pending != null) return pending;
    final future = _prepare();
    _preparing = future;
    try {
      return await future;
    } finally {
      if (identical(_preparing, future)) _preparing = null;
    }
  }

  static Future<({String asr, String vad})> _prepare() async {
    final support = await getApplicationSupportDirectory();
    final dir = Directory('${support.path}/tinyasr-v10-c2e03f2');
    await dir.create(recursive: true);
    for (final entry in _modelAssets.entries) {
      final model = entry.value;
      final target = File('${dir.path}/${model.name}');
      if (await target.exists() &&
          (await sha256.bind(target.openRead()).first).toString() ==
              model.decoded) {
        continue;
      }
      final data = await rootBundle.load('assets/tinyasr/${entry.key}');
      final bytes = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      if (sha256.convert(bytes).toString() != model.compressed) {
        throw StateError('TinyASR asset verification failed');
      }
      // Do not block the UI while inflating the large model.
      final tmp = File('${target.path}.tmp');
      final packed = File('${target.path}.gz.tmp');
      try {
        await packed.writeAsBytes(bytes, flush: true);
        await packed.openRead().transform(gzip.decoder).pipe(tmp.openWrite());
        if ((await sha256.bind(tmp.openRead()).first).toString() !=
            model.decoded) {
          throw StateError('TinyASR unpacked model verification failed');
        }
        await tmp.rename(target.path);
      } finally {
        if (await packed.exists()) await packed.delete();
        if (await tmp.exists()) await tmp.delete();
      }
    }
    return (
      asr: '${dir.path}/en-ru-uk.tzf',
      vad: '${dir.path}/silero_vad.onnx',
    );
  }
}

/// A bounded PCM capture; no audio file, no speech upload and no cloud ASR.
class LocalDictationCapture {
  final AudioRecorder _recorder = AudioRecorder();
  final BytesBuilder _audio = BytesBuilder(copy: true);
  StreamSubscription<Uint8List>? _subscription;
  bool _closed = false;
  bool _started = false;
  bool _failed = false;
  bool _stopRequested = false;
  Future<void>? _closing;

  Future<bool> start({
    required void Function() onLimit,
    void Function(Uint8List)? onPcm,
  }) async {
    if (_closed || _started) return false;
    if (!await _recorder.hasPermission() || _closed) return false;
    final stream = await _recorder.startStream(
      const RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: dictationSampleRate,
        numChannels: 1,
        echoCancel: true,
        noiseSuppress: true,
      ),
    );
    if (_closed) {
      await _recorder.cancel();
      return false;
    }
    _started = true;
    _subscription = stream.listen(
      (chunk) {
        if (_closed || _stopRequested) return;
        final remaining = dictationMaxBytes - _audio.length;
        if (remaining > 0) {
          final accepted = chunk.length <= remaining
              ? chunk
              : Uint8List.sublistView(chunk, 0, remaining);
          _audio.add(accepted);
          onPcm?.call(accepted);
        }
        if (_audio.length >= dictationMaxBytes) {
          _stopRequested = true;
          onLimit();
        }
      },
      onError: (Object _) {
        _failed = true;
        _stopRequested = true;
        onLimit();
      },
    );
    return true;
  }

  Future<Uint8List> stop() async {
    if (_closed || !_started) throw StateError('No dictation recording');
    _stopRequested = true;
    try {
      await _recorder.stop();
      await _subscription?.cancel();
      if (_failed || _closed) throw StateError('Dictation recording failed');
      final bytes = _audio.takeBytes();
      if (bytes.length < 6400 || bytes.length.isOdd) {
        bytes.fillRange(0, bytes.length, 0);
        throw StateError('No usable speech');
      }
      return bytes;
    } finally {
      await close();
    }
  }

  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    _closed = true;
    _stopRequested = true;
    final bytes = _audio.takeBytes();
    bytes.fillRange(0, bytes.length, 0);
    try {
      await _subscription?.cancel();
    } catch (_) {}
    try {
      await _recorder.cancel();
    } catch (_) {}
    try {
      await _recorder.dispose();
    } catch (_) {}
  }
}

/// Pass only PCM and the already-local model paths to a worker isolate.
/// The result is a draft string, not an outgoing message.
Future<String> transcribeOffline(
  Uint8List pcm,
  String language,
  ({String asr, String vad}) model,
) async {
  try {
    return await Isolate.run(
      () => recognizeTinyAsr(
        modelPath: model.asr,
        vadPath: model.vad,
        language: language,
        pcm: pcm,
      ),
    );
  } finally {
    pcm.fillRange(0, pcm.length, 0);
  }
}

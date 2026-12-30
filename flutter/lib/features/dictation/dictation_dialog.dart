// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:async';

import 'package:flutter/material.dart';

import '../i18n/i18n.dart';
import 'dictation_service.dart';
import 'tinyasr_native.dart';

Future<String?> showLocalDictation(
  BuildContext context, {
  required Listenable conversationChanges,
}) => showDialog<String>(
  context: context,
  builder: (_) => _DictationDialog(conversationChanges: conversationChanges),
);

class _DictationDialog extends StatefulWidget {
  const _DictationDialog({required this.conversationChanges});
  final Listenable conversationChanges;

  @override
  State<_DictationDialog> createState() => _DictationDialogState();
}

enum _Stage { ready, preparing, recording, processing, result, failed }

class _DictationDialogState extends State<_DictationDialog>
    with WidgetsBindingObserver {
  final _text = TextEditingController();
  LocalDictationCapture? _capture;
  ({String asr, String vad})? _model;
  _Stage _stage = _Stage.ready;
  String _language = 'ru';
  String? _error;
  Timer? _timer;
  int _elapsed = 0;
  bool _cancelled = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.conversationChanges.addListener(_cancel);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached ||
        (state == AppLifecycleState.inactive && _stage == _Stage.recording)) {
      _cancel();
    }
  }

  void _cancel() {
    if (_cancelled) return;
    _cancelled = true;
    _timer?.cancel();
    final capture = _capture;
    if (capture != null) unawaited(capture.close());
    // Conversation changes can be observed during widget build.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.of(context).pop();
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  bool get _active => mounted && !_cancelled;

  Future<void> _start() async {
    if (!_active || !{_Stage.ready, _Stage.failed}.contains(_stage)) return;
    setState(() {
      _stage = _Stage.preparing;
      _error = null;
      _elapsed = 0;
    });
    try {
      _model = await OfflineDictationModel.prepare();
      if (!_active) return;
      final capture = LocalDictationCapture();
      _capture = capture;
      if (!await capture.start(onLimit: () => unawaited(_finish()))) {
        await capture.close();
        if (_active) {
          setState(() {
            _stage = _Stage.failed;
            _error = tr('Microphone access is unavailable.');
          });
        }
        return;
      }
      if (!_active) {
        await capture.close();
        return;
      }
      setState(() => _stage = _Stage.recording);
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!_active || _stage != _Stage.recording) return;
        setState(() => _elapsed++);
        if (_elapsed >= dictationMaxSeconds) unawaited(_finish());
      });
    } catch (_) {
      final capture = _capture;
      if (capture != null) await capture.close();
      if (_active) {
        setState(() {
          _stage = _Stage.failed;
          _error = tr(
            'The local dictation model or microphone is unavailable. No audio was sent.',
          );
        });
      }
    }
  }

  Future<void> _finish() async {
    if (!_active || _stage != _Stage.recording) return;
    final capture = _capture;
    final model = _model;
    if (capture == null || model == null) return;
    _timer?.cancel();
    setState(() => _stage = _Stage.processing);
    try {
      final pcm = await capture.stop();
      if (!_active) {
        pcm.fillRange(0, pcm.length, 0);
        return;
      }
      final text = await transcribeOffline(pcm, _language, model);
      if (!_active) return;
      if (text.isEmpty) {
        setState(() {
          _stage = _Stage.failed;
          _error = tr('No speech recognized. Try again.');
        });
      } else {
        _text.text = text;
        setState(() => _stage = _Stage.result);
      }
    } catch (_) {
      if (_active) {
        setState(() {
          _stage = _Stage.failed;
          _error = tr('Local recognition failed. No audio was sent.');
        });
      }
    } finally {
      await capture.close();
      if (identical(_capture, capture)) _capture = null;
    }
  }

  @override
  void dispose() {
    _cancelled = true;
    widget.conversationChanges.removeListener(_cancel);
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    final capture = _capture;
    if (capture != null) unawaited(capture.close());
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ready = _stage == _Stage.ready || _stage == _Stage.failed;
    return AlertDialog(
      title: Text(tr('Offline dictation')),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                tr(
                  'TinyASR runs entirely on this device. Audio stays in memory; only the edited draft is inserted.',
                ),
              ),
              const SizedBox(height: 12),
              DropdownButton<String>(
                value: _language,
                isExpanded: true,
                onChanged: ready
                    ? (value) {
                        if (value != null) setState(() => _language = value);
                      }
                    : null,
                items: [
                  for (final e in dictationLanguages.entries)
                    DropdownMenuItem(value: e.key, child: Text(e.value)),
                ],
              ),
              if (_stage == _Stage.preparing)
                Text(tr('Preparing local model…')),
              if (_stage == _Stage.recording)
                Text('${tr('Recording')} $_elapsed / $dictationMaxSeconds s'),
              if (_stage == _Stage.processing)
                Text(tr('Recognizing on this device…')),
              if (_stage == _Stage.preparing || _stage == _Stage.processing)
                const LinearProgressIndicator(),
              if (_stage == _Stage.result)
                TextField(
                  controller: _text,
                  maxLines: 5,
                  minLines: 2,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(labelText: tr('Recognized text')),
                ),
              if (_error != null)
                Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tr('Cancel')),
        ),
        if (ready)
          FilledButton(onPressed: _start, child: Text(tr('Start dictation'))),
        if (_stage == _Stage.recording)
          FilledButton(onPressed: _finish, child: Text(tr('Recognize'))),
        if (_stage == _Stage.result)
          FilledButton(
            onPressed: _text.text.trim().isEmpty
                ? null
                : () => Navigator.of(context).pop(_text.text.trim()),
            child: Text(tr('Insert into draft')),
          ),
      ],
    );
  }
}

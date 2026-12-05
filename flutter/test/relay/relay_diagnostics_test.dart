import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nym_bar/services/relay/relay_diagnostics.dart';
import 'package:nym_bar/services/relay/relay_connection.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

class _FakeSink implements WebSocketSink {
  @override
  void add(dynamic data) {}

  @override
  Future<void> close([int? closeCode, String? closeReason]) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeChannel implements WebSocketChannel {
  final incoming = StreamController<dynamic>();

  @override
  final sink = _FakeSink();

  @override
  Stream<dynamic> get stream => incoming.stream;

  @override
  Future<void> get ready => Future<void>.value();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SecretException implements Exception {
  @override
  String toString() =>
      'wss://user:password@relay.example/path?auth=secret private-message';
}

void main() {
  test('relay failure diagnostics omit exception metadata and contents', () {
    final diagnostic = safeRelayErrorDiagnostic();

    expect(diagnostic, 'socket_error');
    expect(diagnostic, isNot(contains('relay.example')));
    expect(diagnostic, isNot(contains('password')));
    expect(diagnostic, isNot(contains('auth=secret')));
    expect(diagnostic, isNot(contains('private')));
  });

  test('relay rejection diagnostics omit relay supplied text', () {
    final diagnostic = safeRelayRejectionDiagnostic();

    expect(diagnostic, 'relay_rejection');
    expect(diagnostic, isNot(contains('relay.example')));
    expect(diagnostic, isNot(contains('password')));
    expect(diagnostic, isNot(contains('auth=secret')));
    expect(diagnostic, isNot(contains('private message')));
  });

  test('relay socket error logging omits URL and exception contents', () async {
    final channel = _FakeChannel();
    final connection = RelayConnection(
      'wss://user:password@relay.example/path?auth=secret',
      channelFactory: (_) => channel,
    );
    final messages = <String>[];
    final previousDebugPrint = debugPrint;
    debugPrint = (message, {wrapWidth}) {
      if (message != null) messages.add(message);
    };
    try {
      connection.connect();
      await Future<void>.delayed(Duration.zero);
      channel.incoming.addError(_SecretException());
      await Future<void>.delayed(Duration.zero);

      expect(messages, hasLength(1));
      expect(messages.single, '[RelayConnection] socket error (socket_error)');
      expect(messages.single, isNot(contains('relay.example')));
      expect(messages.single, isNot(contains('password')));
      expect(messages.single, isNot(contains('auth=secret')));
      expect(messages.single, isNot(contains('private-message')));
    } finally {
      debugPrint = previousDebugPrint;
      await connection.close();
      await channel.incoming.close();
    }
  });
}

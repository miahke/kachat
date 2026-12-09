import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nym_bar/features/p2p/p2p_models.dart';
import 'package:nym_bar/features/p2p/p2p_service.dart';

class _FakeP2PTransport implements P2PTransport {
  void Function(String senderPubkey, int kind, String content)? onEvent;
  Object? publishError;

  @override
  String get selfPubkey => 'self';

  @override
  Future<void> publishP2P({
    required int kind,
    required List<List<String>> tags,
    required String content,
  }) async {
    final error = publishError;
    if (error != null) throw error;
  }

  @override
  void Function() subscribeP2P(
    void Function(String senderPubkey, int kind, String content) onEvent,
  ) {
    this.onEvent = onEvent;
    return () => this.onEvent = null;
  }
}

void main() {
  test('signaling parse failures log fixed text without input contents', () {
    final transport = _FakeP2PTransport();
    final service = P2PService(transport)..start();
    const privateInput =
        '{"type":"offer","sdp":"PRIVATE-SDP-192.0.2.44-secret"';
    final messages = <String>[];
    final previousDebugPrint = debugPrint;
    debugPrint = (message, {wrapWidth}) {
      if (message != null) messages.add(message);
    };

    try {
      transport.onEvent!(
        'peer',
        P2PConstants.signalingKind,
        privateInput,
      );

      expect(messages, ['P2P signaling message rejected']);
      expect(messages.join('\n'), isNot(contains('PRIVATE-SDP')));
      expect(messages.join('\n'), isNot(contains('192.0.2.44')));
      expect(messages.join('\n'), isNot(contains('secret')));
    } finally {
      debugPrint = previousDebugPrint;
      service.dispose();
    }
  });

  test('unseeded publish errors do not log exception secrets', () async {
    final transport = _FakeP2PTransport()
      ..publishError = StateError('PRIVATE-PUBLISH-TOKEN');
    final service = P2PService(transport);
    final offer = service.shareFile(
      bytes: Uint8List.fromList([1, 2, 3]),
      name: 'private.txt',
      type: 'text/plain',
    );
    final messages = <String>[];
    final previousDebugPrint = debugPrint;
    debugPrint = (message, {wrapWidth}) {
      if (message != null) messages.add(message);
    };

    try {
      await service.stopSeeding(offer.offerId);

      expect(messages, ['P2P unseeded broadcast failed']);
      expect(messages.join('\n'), isNot(contains('PRIVATE-PUBLISH-TOKEN')));
    } finally {
      debugPrint = previousDebugPrint;
      service.dispose();
    }
  });

  test('async signaling handler errors are caught without logging details',
      () async {
    final transport = _FakeP2PTransport();
    final service = P2PService(transport)..start();
    final offer = service.shareFile(
      bytes: Uint8List.fromList([1, 2, 3]),
      name: 'private.txt',
      type: 'text/plain',
    );
    final previousFactory = P2PService.peerConnectionFactory;
    var factoryCalled = false;
    P2PService.peerConnectionFactory = (_) async {
      factoryCalled = true;
      throw StateError('PRIVATE-SDP-AND-TOKEN');
    };
    final messages = <String>[];
    final logged = Completer<void>();
    final previousDebugPrint = debugPrint;
    debugPrint = (message, {wrapWidth}) {
      if (message != null) {
        messages.add(message);
        if (message == 'P2P signaling handler failed' && !logged.isCompleted) {
          logged.complete();
        }
      }
    };

    try {
      transport.onEvent!(
        'peer',
        P2PConstants.signalingKind,
        jsonEncode({
          'type': 'offer',
          'offerId': offer.offerId,
          'transferId': 'transfer',
        }),
      );
      await logged.future.timeout(const Duration(seconds: 1));

      expect(factoryCalled, isTrue);
      expect(messages, ['P2P signaling handler failed']);
      expect(messages.join('\n'), isNot(contains('PRIVATE-SDP-AND-TOKEN')));
    } finally {
      debugPrint = previousDebugPrint;
      P2PService.peerConnectionFactory = previousFactory;
      service.dispose();
    }
  });
}

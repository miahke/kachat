import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nym_bar/features/p2p/p2p_models.dart';
import 'package:nym_bar/features/p2p/p2p_service.dart';

class _FakeP2PTransport implements P2PTransport {
  void Function(String senderPubkey, int kind, String content)? onEvent;

  @override
  String get selfPubkey => 'self';

  @override
  Future<void> publishP2P({
    required int kind,
    required List<List<String>> tags,
    required String content,
  }) async {}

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
}

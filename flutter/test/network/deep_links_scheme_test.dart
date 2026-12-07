import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nym_bar/services/platform/deep_links.dart';

void main() {
  test('Nymchat deep links require HTTP or HTTPS and the approved host', () {
    for (final scheme in ['http', 'https']) {
      final link = parseNymLink('$scheme://web.nymchat.app/#welcome');
      expect(link?.kind, NymLinkKind.channel);
      expect(link?.channel, 'welcome');
    }
    for (final url in [
      'ftp://web.nymchat.app/#welcome',
      'custom://web.nymchat.app/#welcome',
      '//web.nymchat.app/#welcome',
      'https://example.com/#welcome',
    ]) {
      expect(parseNymLink(url), isNull, reason: url);
    }
  });

  test('invalid initial link is logged without any URI data', () async {
    const secret = 'bearer-secret-123';
    final previousDebugPrint = debugPrint;
    final fakeAppLinks = _FakeAppLinks(
      initialLink: Uri.parse(
        'https://untrusted.example/private/path?token=$secret',
      ),
    );
    final messages = <String>[];
    debugPrint = (String? message, {int? wrapWidth}) {
      if (message != null) messages.add(message);
    };
    final service = DeepLinkService(
      _NoopDeepLinkTarget(),
      appLinks: fakeAppLinks,
    );
    try {
      await service.start();
      fakeAppLinks.links.addError(StateError('token=$secret'));
      await Future<void>.delayed(Duration.zero);

      expect(messages, contains('[DeepLinkService] ignored unsupported link'));
      expect(messages, contains('[DeepLinkService] link stream error'));
      expect(messages.join('\n'), isNot(contains(secret)));
      expect(messages.join('\n'), isNot(contains('untrusted.example')));
      expect(messages.join('\n'), isNot(contains('/private/path')));
      expect(messages.join('\n'), isNot(contains('?token=')));
    } finally {
      await service.dispose();
      await fakeAppLinks.links.close();
      debugPrint = previousDebugPrint;
    }
  });
}

class _FakeAppLinks extends Fake implements AppLinks {
  _FakeAppLinks({required this.initialLink});

  final Uri initialLink;
  final StreamController<Uri> links = StreamController<Uri>.broadcast();

  @override
  Future<Uri?> getInitialLink() async => initialLink;

  @override
  Stream<Uri> get uriLinkStream => links.stream;
}

class _NoopDeepLinkTarget extends Fake implements DeepLinkTarget {}

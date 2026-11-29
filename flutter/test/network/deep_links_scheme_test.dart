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
}

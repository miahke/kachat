import 'package:flutter_test/flutter_test.dart';
import 'package:nym_bar/features/messages/inline_network_image.dart';

void main() {
  const secretUrl =
      'https://alice:password@images.example/private/user-42/avatar.png'
      '?token=secret-token#private-fragment';

  test('response diagnostic contains no URL or hostname', () {
    final diagnostic = inlineImageResponseDiagnostic(status: 403, length: 0);

    expect(diagnostic, '[img-fetch] status=403 len=0');
    expect(diagnostic, isNot(contains(secretUrl)));
    for (final secret in [
      'alice',
      'password',
      'images.example',
      'https://',
      'private',
      'user-42',
      'avatar.png',
      'secret-token',
      'private-fragment',
    ]) {
      expect(diagnostic, isNot(contains(secret)));
    }
  });

  test('error diagnostic contains type but no exception text or URL', () {
    final diagnostic = inlineImageErrorDiagnostic(
      StateError('request failed for secret-token'),
    );

    expect(diagnostic, '[img-fetch] ERROR type=StateError');
    expect(diagnostic, isNot(contains(secretUrl)));
    for (final secret in [
      'secret-token',
      'request failed',
      'images.example',
      'https://',
      'private',
    ]) {
      expect(diagnostic, isNot(contains(secret)));
    }
  });
}

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:nym_bar/services/api/proxy_reachability.dart';

class _FakeClient extends http.BaseClient {
  _FakeClient(this._send);
  final Future<http.StreamedResponse> Function(http.BaseRequest) _send;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      _send(request);
}

void main() {
  test('timeouts are classified as proxy unreachability', () {
    expect(proxyUnreachable(TimeoutException('stalled')), isTrue);
  });

  test(
    'media probe treats a stalled worker body as unreachable and cancels it',
    () async {
      var cancelled = false;
      late StreamController<List<int>> body;
      body = StreamController<List<int>>(
        onCancel: () {
          cancelled = true;
        },
      );
      final client = _FakeClient(
        (request) async => http.StreamedResponse(
          body.stream,
          200,
          headers: const {'content-type': 'application/json'},
          request: request,
        ),
      );
      final result = await mediaProxyUnreachable(
        'https://proxy.example/media',
        client: client,
        responseTimeout: const Duration(milliseconds: 50),
      );
      expect(result, isTrue);
      expect(cancelled, isTrue);
      await body.close();
    },
  );

  test('media probe returns reachable for a CORS worker response', () async {
    final client = _FakeClient(
      (request) async => http.StreamedResponse(
        Stream.value(<int>[1, 2, 3]),
        200,
        headers: const {'access-control-allow-origin': '*'},
        request: request,
      ),
    );
    expect(
      await mediaProxyUnreachable(
        'https://proxy.example/media',
        client: client,
        responseTimeout: const Duration(seconds: 1),
      ),
      isFalse,
    );
  });

  test('media probe treats an edge timeout status as unreachable', () async {
    final client = _FakeClient(
      (request) async =>
          http.StreamedResponse(const Stream.empty(), 524, request: request),
    );
    expect(
      await mediaProxyUnreachable(
        'https://proxy.example/media',
        client: client,
        responseTimeout: const Duration(seconds: 1),
      ),
      isTrue,
    );
  });
}

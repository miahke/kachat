// SPDX-License-Identifier: AGPL-3.0-only
import 'dart:async';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'routing_gateway.dart';

/// Native transport secrets are never included in user-visible status or diagnostics.
class NetworkController extends ChangeNotifier {
  NetworkController({
    MethodChannel? channel,
    bool Function()? supported,
    Future<RoutingGateway> Function()? gatewayFactory,
  }) : _channel = channel ?? const MethodChannel('app.panchat/network'),
       _supported = supported ?? (() => Platform.isAndroid),
       _gatewayFactory = gatewayFactory ?? (() => RoutingGateway.start());
  static final instance = NetworkController();
  final MethodChannel _channel;
  final bool Function() _supported;
  final Future<RoutingGateway> Function() _gatewayFactory;
  RoutingGateway? _gateway;
  Timer? _poll;
  Map<String, dynamic> _snapshot = {};
  String? _routeKey;
  bool _refreshing = false;
  bool _initialized = false;
  int _revision = 0;
  bool busy = false;
  bool _disposed = false;
  String probeState = 'idle';
  String? probeMessage;
  HttpClient? _probeClient;
  final Set<MediaRouteSession> _mediaSessions = {};

  MediaRouteSession? beginMediaSession() {
    final gateway = _gateway;
    if (busy || gateway == null || _snapshot['selected'] is! bool) return null;
    final direct = _snapshot['selected'] == false && reportedRoute == 'DIRECT';
    if (direct && gateway.mode != GatewayMode.direct) return null;
    if (!direct &&
        (_snapshot['selected'] != true ||
            !{'TOR', 'PROXY'}.contains(reportedRoute) ||
            state != 'READY' ||
            gateway.mode != GatewayMode.socks)) {
      return null;
    }
    final credential = gateway.mediaCredential();
    if (credential == null) return null;
    late final MediaRouteSession session;
    session = MediaRouteSession._(
      gateway,
      credential,
      direct,
      () => _mediaSessions.remove(session),
    );
    _mediaSessions.add(session);
    return session;
  }

  void _invalidateMediaSessions() {
    for (final session in _mediaSessions.toList()) {
      session.dispose();
    }
  }

  /// True on platforms with the native routing stack; elsewhere this controller stays inert.
  bool get supported => _supported();

  /// True once initialization has started.
  bool get initialized => _initialized;

  /// The route explicitly reported by native code, or null while unknown.
  String? get reportedRoute => _snapshot['route'] as String?;

  String get route =>
      _snapshot['route'] as String? ?? (selected ? 'BLOCKED' : 'DIRECT');
  Map<String, dynamic> get tor =>
      Map<String, dynamic>.from((_snapshot['tor'] as Map?) ?? {});
  String? get statusError => _snapshot['error'] as String?;

  Future<Map<String, dynamic>> torSettings() async =>
      await _channel.invokeMapMethod<String, dynamic>('torSettings') ?? {};
  Future<Map<String, dynamic>> proxySettings() async =>
      await _channel.invokeMapMethod<String, dynamic>('proxySettings') ?? {};

  Future<void> checkConnection() async {
    if (probeState == 'checking') return;
    final gateway = _gateway;
    if (!selected ||
        state != 'READY' ||
        gateway == null ||
        gateway.mode != GatewayMode.socks) {
      probeState = 'error';
      probeMessage = 'Сначала подключите защищённый маршрут.';
      notifyListeners();
      return;
    }
    final revision = _revision;
    final key = _routeKey;
    probeState = 'checking';
    probeMessage = 'Проверяем HTTPS через выбранный прокси…';
    notifyListeners();
    final client = NetworkHttpOverrides(gateway).createHttpClient(null)
      ..connectionTimeout = const Duration(seconds: 12);
    _probeClient = client;
    try {
      final request = await client
          .headUrl(Uri.https('web.nymchat.app', '/'))
          .timeout(const Duration(seconds: 15));
      request.followRedirects = false;
      final response = await request.close().timeout(
        const Duration(seconds: 15),
      );
      await response.drain<void>().timeout(const Duration(seconds: 5));
      if (!_disposed && revision == _revision && key == _routeKey) {
        probeState = 'ok';
        probeMessage =
            'Сервер ответил через выбранный прокси (HTTPS, HTTP ${response.statusCode}). Доставка сообщений проверяется отдельно.';
      }
    } catch (_) {
      if (!_disposed && revision == _revision && key == _routeKey) {
        probeState = 'error';
        probeMessage = 'Нет HTTPS-ответа через выбранный прокси. Проверьте туннель и доступность сервера.';
      }
    } finally {
      client.close(force: true);
      if (identical(_probeClient, client)) _probeClient = null;
      if (!_disposed) notifyListeners();
    }
  }

  String? error;
  final Set<FutureOr<void> Function()> _nativeRouteGuards = {};
  bool get selected =>
      _snapshot['selected'] == true ||
      (supported && _snapshot['selected'] != false);
  String get state => _snapshot['state'] as String? ?? 'STOPPED';
  List<Map<String, dynamic>> get events =>
      ((_snapshot['events'] as List?) ?? [])
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
  bool get nativeNetworkAllowed =>
      !selected &&
      (!supported ||
          (!busy &&
              !_disposed &&
              reportedRoute == 'DIRECT' &&
              _gateway?.mode == GatewayMode.direct));

  void registerNativeGuard(FutureOr<void> Function() guard) =>
      _nativeRouteGuards.add(guard);
  void unregisterNativeGuard(FutureOr<void> Function() guard) =>
      _nativeRouteGuards.remove(guard);

  Future<void> initialize() async {
    if (_initialized || !_supported()) return;
    _initialized = true;
    // Default BLOCKED until persisted native selection is known, before any account/network boot.
    _gateway = await _gatewayFactory();
    HttpOverrides.global = NetworkHttpOverrides(_gateway!);
    final revision = _revision;
    try {
      final value =
          await _channel.invokeMapMethod<String, dynamic>('initialize') ?? {};
      if (!busy && revision == _revision) _apply(value);
    } catch (_) {
      if (!busy && revision == _revision) {
        _snapshot = {
          'selected': true,
          'state': 'ERROR',
          'error': 'Настройки сети недоступны; прямой выход заблокирован.',
        };
      }
    }
    _poll = Timer.periodic(const Duration(seconds: 1), (_) => refresh());
    notifyListeners();
  }

  Future<void> refresh() async {
    if (_refreshing || !_initialized || busy) return;
    _refreshing = true;
    final revision = _revision;
    try {
      final value =
          await _channel.invokeMapMethod<String, dynamic>('snapshot') ?? {};
      if (!busy && revision == _revision) _apply(value);
    } catch (_) {
      if (!busy && revision == _revision) {
        _invalidateMediaSessions();
        _probeClient?.close(force: true);
        probeState = 'idle';
        probeMessage = null;
        _gateway?.block();
        _routeKey = null;
        _snapshot = {
          'selected': true,
          'state': 'ERROR',
          'error': 'Настройки сети недоступны; прямой выход заблокирован.',
        };
        // A previously permitted native connection must also be closed.
        for (final guard in _nativeRouteGuards.toList()) {
          unawaited(Future<void>.sync(guard).catchError((Object _) {}));
        }
        notifyListeners();
      }
    } finally {
      _refreshing = false;
    }
  }

  void _apply(Map<String, dynamic> value) {
    if (_disposed) return;
    // An absent or malformed selected flag never means permission to connect directly.
    if (value['selected'] is! bool) {
      throw const FormatException('Missing route selection');
    }
    if (value['selected'] == false && value['route'] != 'DIRECT') {
      throw const FormatException('Inconsistent direct route');
    }
    if (value['selected'] == true && value['route'] == 'DIRECT') {
      throw const FormatException('Inconsistent protected route');
    }
    final changed = !const DeepCollectionEquality().equals(_snapshot, value);
    _snapshot = value;
    final external = value['route'] == 'PROXY';
    final protectedRoute = external || value['route'] == 'TOR';
    final socks = (external ? value['proxy'] : value['socks']) as Map?;
    final key = !selected
        ? 'DIRECT'
        : protectedRoute && state == 'READY' && socks != null
        ? '${value['generation']}:${socks['host']}:${socks['type']}:${socks['port']}:${socks['username']}:${socks['password']}'
        : 'BLOCKED';
    if (_routeKey != key) {
      _invalidateMediaSessions();
      _probeClient?.close(force: true);
      probeState = 'idle';
      probeMessage = null;
      if (selected) {
        for (final guard in _nativeRouteGuards.toList()) {
          unawaited(
            Future<void>.sync(guard).catchError((Object _) {
              _gateway?.block();
              _routeKey = null;
              error = 'Не удалось закрыть прежнее сетевое соединение.';
            }),
          );
        }
      }
      if (!selected) {
        _gateway?.useDirect();
      } else if (protectedRoute && state == 'READY' && socks != null) {
        _gateway?.useSocks(
          SocksTarget(
            socks['port'] as int,
            socks['username'] as String,
            socks['password'] as String,
            host: external ? socks['host'] as String : '127.0.0.1',
            type: external ? socks['type'] as String : 'SOCKS5',
          ),
        );
      } else {
        _gateway?.block();
      }
      _routeKey = key;
    }
    if (changed) notifyListeners();
  }

  Future<void> command(String method, [Map<String, dynamic>? arguments]) async {
    if (busy) return;
    if (!const {'connectTor', 'connectProxy', 'direct'}.contains(method)) {
      throw ArgumentError.value(
        method,
        'method',
        'Unsupported network command',
      );
    }
    // An older native RPC must never overwrite the result of this user action.
    _revision++;
    busy = true;
    error = null;
    final switching = {'connectTor', 'connectProxy', 'direct'}.contains(method);
    try {
      if (switching) _invalidateMediaSessions();
      if (method == 'connectTor') {
        await _channel.invokeMethod<void>('validateTor', arguments);
      }
      if (switching) {
        _gateway?.block();
        _routeKey = null;
      }
      if (method == 'connectTor' || method == 'connectProxy') {
        final nextRoute = method == 'connectTor' ? 'TOR' : 'PROXY';
        _snapshot = {
          ..._snapshot,
          'selected': true,
          'state': 'STARTING',
          'route': nextRoute,
        };
        // Persist fail-closed selection before awaiting native connection teardown.
        await _channel.invokeMethod<void>('select', {'route': nextRoute});
        for (final guard in _nativeRouteGuards.toList()) {
          await guard();
        }
      }
      notifyListeners();
      _apply(
        await _channel.invokeMapMethod<String, dynamic>(method, arguments) ??
            {},
      );
    } on PlatformException catch (e) {
      error = e.code == 'TOR_BRIDGE'
          ? e.message ?? 'Некорректная строка моста Tor.'
          : 'Не удалось выполнить действие. Проверьте параметры подключения.';
    } catch (_) {
      error = 'Не удалось выполнить действие. Проверьте параметры подключения.';
    } finally {
      busy = false;
      unawaited(refresh());
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _invalidateMediaSessions();
    _disposed = true;
    _probeClient?.close(force: true);
    _poll?.cancel();
    unawaited(_gateway?.dispose());
    super.dispose();
  }
}

/// Media operations pinned to one gateway generation.
class MediaRouteSession {
  MediaRouteSession._(
    this._gateway,
    this._credential,
    this.direct,
    this._onDispose,
  );
  final RoutingGateway _gateway;
  final String _credential;
  final bool direct;
  final void Function() _onDispose;
  final Set<HttpClient> _clients = {};
  bool _active = true;
  bool get valid => _active && _gateway.mediaCredential() == _credential;

  HttpClient createClient() {
    if (!valid) throw StateError('Media route changed');
    final client = NetworkHttpOverrides(
      _gateway,
      password: _credential,
    ).createHttpClient(null);
    _clients.add(client);
    return client;
  }

  void releaseClient(HttpClient client) {
    _clients.remove(client);
    client.close(force: true);
  }

  void cancelActive() {
    for (final client in _clients.toList()) {
      releaseClient(client);
    }
  }

  void dispose() {
    if (!_active) return;
    _active = false;
    cancelActive();
    _onDispose();
  }
}

/// Every Dart HTTPS/WSS connection uses the lifetime loopback adapter, including DIRECT mode.
/// Keeping a stable proxy endpoint lets route changes terminate pooled connections safely.
class NetworkHttpOverrides extends HttpOverrides {
  NetworkHttpOverrides(this.gateway, {this.password});
  final RoutingGateway gateway;
  final String? password;
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    client.findProxy = (_) => 'PROXY 127.0.0.1:${gateway.port}';
    client.addProxyCredentials(
      '127.0.0.1',
      gateway.port,
      'panchat',
      HttpClientBasicCredentials(
        gateway.username,
        password ?? gateway.password,
      ),
    );
    client.authenticateProxy = (host, port, scheme, realm) async {
      if (host != '127.0.0.1' ||
          port != gateway.port ||
          scheme.toLowerCase() != 'basic') {
        return false;
      }
      client.addProxyCredentials(
        host,
        port,
        realm ?? 'panchat',
        HttpClientBasicCredentials(
          gateway.username,
          password ?? gateway.password,
        ),
      );
      return true;
    };
    return client;
  }
}

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nym_bar/features/network/network_controller.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('app.panchat/test-network');

  test(
    'reported route stays unknown until a native route is received',
    () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        throw PlatformException(code: 'synthetic_failure');
      });
      final original = HttpOverrides.current;
      final controller = NetworkController(
        channel: channel,
        supported: () => true,
      );
      addTearDown(() {
        controller.dispose();
        HttpOverrides.global = original;
        messenger.setMockMethodCallHandler(channel, null);
      });
      expect(controller.reportedRoute, isNull);
      expect(controller.nativeNetworkAllowed, isFalse);
      await controller.initialize();
      expect(controller.reportedRoute, isNull);
      expect(controller.state, 'ERROR');
      expect(controller.nativeNetworkAllowed, isFalse);
    },
  );

  test('unchanged status polls do not rebuild settings but changed state still notifies', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    var state = 'STOPPED';
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => {'selected': true, 'state': state},
    );
    final original = HttpOverrides.current;
    final controller = NetworkController(
      channel: channel,
      supported: () => true,
    );
    addTearDown(() {
      controller.dispose();
      HttpOverrides.global = original;
      messenger.setMockMethodCallHandler(channel, null);
    });
    await controller.initialize();
    var notifications = 0;
    controller.addListener(() {
      notifications++;
    });
    for (var i = 0; i < 20; i++) {
      await controller.refresh();
    }
    expect(notifications, 0);
    expect(controller.nativeNetworkAllowed, isFalse);
    state = 'ERROR';
    await controller.refresh();
    expect(notifications, 1);
    expect(controller.state, 'ERROR');
    expect(controller.nativeNetworkAllowed, isFalse);
  });

  test('late snapshot failure cannot undo explicit direct selection', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final started = Completer<void>();
    final stale = Completer<Map<String, dynamic>>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'initialize':
          return {'selected': true, 'state': 'STOPPED'};
        case 'snapshot':
          started.complete();
          return stale.future;
        case 'direct':
          return {'selected': false, 'route': 'DIRECT', 'state': 'STOPPED'};
        default:
          throw StateError('Unexpected method');
      }
    });
    final original = HttpOverrides.current;
    final controller = NetworkController(
      channel: channel,
      supported: () => true,
    );
    addTearDown(() {
      controller.dispose();
      HttpOverrides.global = original;
      messenger.setMockMethodCallHandler(channel, null);
    });
    await controller.initialize();
    final pending = controller.refresh();
    await started.future;
    await controller.command('direct');
    stale.completeError(PlatformException(code: 'synthetic_snapshot_failure'));
    await pending;
    expect(controller.selected, false);
    expect(controller.nativeNetworkAllowed, true);
  });

  test(
    'late DIRECT snapshot cannot undo a completed protected selection',
    () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final snapshotStarted = Completer<void>();
      final staleSnapshot = Completer<Map<String, dynamic>>();
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'initialize':
            return {'selected': false, 'route': 'DIRECT', 'state': 'STOPPED'};
          case 'snapshot':
            snapshotStarted.complete();
            return staleSnapshot.future;
          case 'select':
            return null;
          case 'connectProxy':
            return {'selected': true, 'state': 'STARTING'};
          default:
            throw StateError('Unexpected method');
        }
      });
      final originalOverrides = HttpOverrides.current;
      final controller = NetworkController(
        channel: channel,
        supported: () => true,
      );
      addTearDown(() {
        controller.dispose();
        HttpOverrides.global = originalOverrides;
        messenger.setMockMethodCallHandler(channel, null);
      });
      await controller.initialize();
      final pending = controller.refresh();
      await snapshotStarted.future;
      await controller.command('connectProxy', {'type': 'SOCKS5'});
      expect(controller.selected, true);
      staleSnapshot.complete({
        'selected': false,
        'route': 'DIRECT',
        'state': 'STOPPED',
      });
      await pending;
      expect(controller.selected, true);
      expect(controller.nativeNetworkAllowed, false);
    },
  );

  test(
    'selection persists before guards and guard failure releases busy state',
    () async {
      final order = <String>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        order.add(call.method);
        return {'selected': true, 'state': 'READY'};
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final controller = NetworkController(channel: channel);
      addTearDown(controller.dispose);
      Future<void> guard() async {
        order.add('guard');
        throw StateError('synthetic failure');
      }

      controller.registerNativeGuard(guard);
      await controller.command('connectProxy', {'type': 'SOCKS5'});
      expect(order, ['select', 'guard']);
      expect(controller.busy, false);
      expect(controller.selected, true);
      expect(controller.error, isNotNull);
      controller.unregisterNativeGuard(guard);
      await controller.command('connectProxy', {'type': 'SOCKS5'});
      expect(order, ['select', 'guard', 'select', 'connectProxy']);
      expect(controller.busy, false);
    },
  );

  test(
    'Tor bridge validation failure does not replace the current route',
    () async {
      final methods = <String>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        methods.add(call.method);
        if (call.method == 'validateTor') {
          throw PlatformException(
            code: 'TOR_BRIDGE',
            message: 'Некорректная строка моста: 1',
          );
        }
        return {'selected': false, 'route': 'DIRECT', 'state': 'STOPPED'};
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final controller = NetworkController(
        channel: channel,
        supported: () => true,
      );
      addTearDown(controller.dispose);
      await controller.command('connectTor', {
        'mode': 'OBFS4',
        'bridges': 'invalid',
        'socksPort': 19050,
      });
      expect(methods, ['validateTor']);
      expect(controller.error, contains('мост'));
      expect(controller.busy, false);
    },
  );

  test(
    'malformed direct snapshot fails closed and never enables native traffic',
    () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var snapshot = <String, dynamic>{
        'selected': false,
        'route': 'DIRECT',
        'state': 'STOPPED',
      };
      messenger.setMockMethodCallHandler(channel, (_) async => snapshot);
      final original = HttpOverrides.current;
      final controller = NetworkController(
        channel: channel,
        supported: () => true,
      );
      addTearDown(() {
        controller.dispose();
        HttpOverrides.global = original;
        messenger.setMockMethodCallHandler(channel, null);
      });
      await controller.initialize();
      expect(controller.nativeNetworkAllowed, isTrue);
      snapshot = {'selected': false, 'route': 'TOR', 'state': 'READY'};
      await controller.refresh();
      expect(controller.nativeNetworkAllowed, isFalse);
      expect(controller.state, 'ERROR');
      snapshot = {'selected': false, 'state': 'STOPPED'};
      await controller.refresh();
      expect(controller.nativeNetworkAllowed, isFalse);
      snapshot = {'selected': false, 'route': 'DIRECT', 'state': 'STOPPED'};
      await controller.refresh();
      expect(controller.nativeNetworkAllowed, isTrue);
    },
  );
}

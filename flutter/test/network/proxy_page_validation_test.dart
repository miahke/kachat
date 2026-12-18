import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nym_bar/features/network/network_controller.dart';
import 'package:nym_bar/features/network/proxy_page.dart';

class _ProxyFake extends NetworkController {
  final calls = <String>[];
  int loads = 0;
  Object? loadError;
  Map<String, dynamic> saved = {};

  @override
  String get route => 'DIRECT';

  @override
  String get state => 'STOPPED';

  @override
  Future<Map<String, dynamic>> proxySettings() async {
    loads++;
    if (loadError != null) throw loadError!;
    return saved;
  }

  @override
  Future<void> command(String method, [Map<String, dynamic>? arguments]) async {
    calls.add(method);
  }
}

void main() {
  testWidgets('password without username is rejected before connecting', (
    tester,
  ) async {
    final controller = _ProxyFake();
    await tester.pumpWidget(
      MaterialApp(home: ProxyPage(controller: controller)),
    );
    await tester.pumpAndSettle();
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(1), 'proxy.example');
    await tester.enterText(fields.at(2), '1080');
    await tester.enterText(fields.at(4), 'secret');
    await tester.scrollUntilVisible(
      find.text('Подключить и проверить HTTPS'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Подключить и проверить HTTPS'));
    await tester.pump();
    expect(find.text('Укажите логин вместе с паролем.'), findsOneWidget);
    expect(controller.calls, isEmpty);
  });

  testWidgets('saved proxy load failure offers retry and restores fields', (
    tester,
  ) async {
    final controller = _ProxyFake()..loadError = StateError('synthetic');
    await tester.pumpWidget(
      MaterialApp(home: ProxyPage(controller: controller)),
    );
    await tester.pumpAndSettle();
    expect(find.text('Повторить загрузку настроек'), findsOneWidget);
    controller
      ..loadError = null
      ..saved = {
        'type': 'HTTP',
        'host': 'proxy.example',
        'port': 8080,
        'username': 'demo',
        'password': 'secret',
      };
    await tester.tap(find.text('Повторить загрузку настроек'));
    await tester.pumpAndSettle();
    expect(controller.loads, 2);
    expect(find.text('proxy.example'), findsOneWidget);
    expect(find.text('Повторить загрузку настроек'), findsNothing);
  });
}

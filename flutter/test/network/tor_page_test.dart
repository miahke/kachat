import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nym_bar/features/network/tor_page.dart';
import 'package:nym_bar/features/network/network_controller.dart';

class TorFake extends NetworkController {
  String phase = 'STARTING';
  int percent = 42;
  void updatePhase(String value) {
    phase = value;
    notifyListeners();
  }

  final calls = <(String, Map<String, dynamic>?)>[];
  final settingsResponses = <Future<Map<String, dynamic>> Function()>[];
  int settingsCalls = 0;
  Completer<Map<String, dynamic>>? settings;
  @override
  String get route => 'TOR';
  @override
  bool get selected => true;
  @override
  String get state => phase;
  @override
  Map<String, dynamic> get tor => {
    'percent': percent,
    'stage': 'BOOTSTRAPPING',
  };
  @override
  Future<Map<String, dynamic>> torSettings() {
    settingsCalls++;
    if (settingsResponses.isNotEmpty) return settingsResponses.removeAt(0)();
    return settings?.future ??
        Future.value({
          'mode': 'WEBTUNNEL',
          'bridges': 'webtunnel 192.0.2.1:443 synthetic',
          'socksPort': 19050,
        });
  }

  @override
  Future<void> command(String method, [Map<String, dynamic>? args]) async {
    calls.add((method, args));
  }
}

void main() {
  testWidgets('Tor controls stay disabled while settings load', (tester) async {
    final c = TorFake()..settings = Completer<Map<String, dynamic>>();
    await tester.pumpWidget(
      MaterialApp(
        // Tests exercise input state, not the host engine's GPU shader bundle.
        theme: ThemeData(splashFactory: InkRipple.splashFactory),
        home: TorPage(controller: c),
      ),
    );

    expect(
      tester.widget<TextField>(find.byKey(const Key('tor-bridges'))).enabled,
      isFalse,
    );
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, 'Вставить мосты'))
          .onPressed,
      isNull,
    );
    await tester.tap(find.text('Дополнительные параметры'));
    await tester.pumpAndSettle();
    expect(
      tester.widgetList<TextField>(find.byType(TextField)).last.enabled,
      isFalse,
    );

    c.settings!.complete({
      'mode': 'WEBTUNNEL',
      'bridges': 'webtunnel 192.0.2.1:443 synthetic',
      'socksPort': 19050,
    });
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byKey(const Key('tor-bridges'))).enabled,
      isTrue,
    );
    expect(
      tester.widgetList<TextField>(find.byType(TextField)).last.enabled,
      isTrue,
    );
    c.dispose();
  });

  testWidgets('Tor settings retry cannot start overlapping loads', (
    tester,
  ) async {
    final retry = Completer<Map<String, dynamic>>();
    final overlappingRetry = Completer<Map<String, dynamic>>();
    final c = TorFake()
      ..settingsResponses.add(() => Future.error(StateError('read failed')))
      ..settingsResponses.add(() => retry.future)
      ..settingsResponses.add(() => overlappingRetry.future);
    await tester.pumpWidget(MaterialApp(home: TorPage(controller: c)));
    await tester.pumpAndSettle();
    expect(c.settingsCalls, 1);

    final retryButton = find.text('Повторить загрузку настроек');
    await tester.scrollUntilVisible(
      retryButton,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(retryButton);
    await tester.pump();
    expect(c.settingsCalls, 2);
    expect(
      tester
          .widget<TextButton>(
            find.widgetWithText(TextButton, 'Повторить загрузку настроек'),
          )
          .onPressed,
      isNull,
    );
    await tester.tap(retryButton);
    await tester.pump();
    expect(c.settingsCalls, 2);

    retry.complete({
      'mode': 'WEBTUNNEL',
      'bridges': 'webtunnel 192.0.2.1:443 synthetic',
      'socksPort': 19050,
    });
    await tester.pumpAndSettle();
    const userDraft = 'webtunnel user bridge draft';
    await tester.enterText(find.byKey(const Key('tor-bridges')), userDraft);
    overlappingRetry.complete({
      'mode': 'WEBTUNNEL',
      'bridges': 'webtunnel stale retry result',
      'socksPort': 19050,
    });
    await tester.pumpAndSettle();

    expect(c.settingsCalls, 2);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('tor-bridges')))
          .controller!
          .text,
      userDraft,
    );
    c.dispose();
  });

  testWidgets('clipboard paste is discarded after switching Tor mode', (
    tester,
  ) async {
    final c = TorFake();
    final clipboard = Completer<Map<String, dynamic>?>();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async =>
          call.method == 'Clipboard.getData' ? clipboard.future : null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    await tester.pumpWidget(MaterialApp(home: TorPage(controller: c)));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Вставить мосты'));
    await tester.tap(find.text('Вставить мосты'));
    await tester.pump();

    await tester.tap(find.byKey(const Key('tor-mode')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Snowflake').last);
    await tester.pumpAndSettle();
    clipboard.complete({'text': 'webtunnel stale clipboard value'});
    await tester.pumpAndSettle();

    expect(
      tester
          .widget<TextField>(find.byKey(const Key('tor-bridges')))
          .controller!
          .text,
      isEmpty,
    );
    expect(find.textContaining('Snowflake использует'), findsOneWidget);
    c.dispose();
  });

  testWidgets(
    'clipboard paste is discarded after draft changes and is restored',
    (tester) async {
      final c = TorFake();
      final clipboard = Completer<Map<String, dynamic>?>();
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async =>
            call.method == 'Clipboard.getData' ? clipboard.future : null,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );

      await tester.pumpWidget(MaterialApp(home: TorPage(controller: c)));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Вставить мосты'));
      await tester.tap(find.text('Вставить мосты'));
      await tester.pump();

      const original = 'webtunnel 192.0.2.1:443 synthetic';
      await tester.enterText(
        find.byKey(const Key('tor-bridges')),
        'temporary edit',
      );
      await tester.enterText(find.byKey(const Key('tor-bridges')), original);
      clipboard.complete({'text': 'webtunnel stale clipboard value'});
      await tester.pumpAndSettle();

      expect(
        tester
            .widget<TextField>(find.byKey(const Key('tor-bridges')))
            .controller!
            .text,
        original,
      );
      c.dispose();
    },
  );

  testWidgets(
    'clipboard failure keeps the bridge draft and shows a local error',
    (tester) async {
      final c = TorFake();
      final clipboard = Completer<Map<String, dynamic>?>();
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async =>
            call.method == 'Clipboard.getData' ? clipboard.future : null,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );

      await tester.pumpWidget(MaterialApp(home: TorPage(controller: c)));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Вставить мосты'));
      const draft = 'webtunnel keep this draft';
      await tester.enterText(find.byKey(const Key('tor-bridges')), draft);
      await tester.tap(find.text('Вставить мосты'));
      await tester.pump();

      clipboard.completeError(
        PlatformException(
          code: 'clipboard_unavailable',
          message: 'Clipboard access denied',
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.textContaining('Не удалось прочитать буфер обмена'),
        findsOneWidget,
      );
      expect(
        tester
            .widget<TextField>(find.byKey(const Key('tor-bridges')))
            .controller!
            .text,
        draft,
      );
      expect(tester.takeException(), isNull);
      c.dispose();
    },
  );

  testWidgets('successful clipboard retry clears its local error', (
    tester,
  ) async {
    final c = TorFake();
    final firstRead = Completer<Map<String, dynamic>?>();
    var clipboardReads = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method != 'Clipboard.getData') return null;
        clipboardReads++;
        if (clipboardReads == 1) return firstRead.future;
        return {'text': 'webtunnel recovered bridge'};
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    await tester.pumpWidget(MaterialApp(home: TorPage(controller: c)));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Вставить мосты'));
    await tester.tap(find.text('Вставить мосты'));
    await tester.pump();
    firstRead.completeError(PlatformException(code: 'clipboard_unavailable'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Не удалось прочитать буфер обмена'),
      findsOneWidget,
    );

    await tester.tap(find.text('Вставить мосты'));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('Не удалось прочитать буфер обмена'),
      findsNothing,
    );
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('tor-bridges')))
          .controller!
          .text,
      'webtunnel recovered bridge',
    );
    c.dispose();
  });

  testWidgets('successful paste keeps an unrelated local error', (
    tester,
  ) async {
    final c = TorFake();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => call.method == 'Clipboard.getData'
          ? {'text': 'webtunnel pasted bridge'}
          : null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    await tester.pumpWidget(MaterialApp(home: TorPage(controller: c)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Дополнительные параметры'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'not-a-port');
    await tester.scrollUntilVisible(
      find.byKey(const Key('tor-connect')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key('tor-connect')));
    await tester.pumpAndSettle();
    expect(find.text('Порт должен быть от 1024 до 65535.'), findsOneWidget);

    await tester.ensureVisible(find.text('Вставить мосты'));
    await tester.tap(find.text('Вставить мосты'));
    await tester.pumpAndSettle();

    expect(find.text('Порт должен быть от 1024 до 65535.'), findsOneWidget);
    expect(
      find.textContaining('Не удалось прочитать буфер обмена'),
      findsNothing,
    );
    c.dispose();
  });

  testWidgets('newer clipboard request wins when reads finish out of order', (
    tester,
  ) async {
    final c = TorFake();
    final firstRead = Completer<Map<String, dynamic>?>();
    final secondRead = Completer<Map<String, dynamic>?>();
    var clipboardReads = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method != 'Clipboard.getData') return null;
        clipboardReads++;
        return clipboardReads == 1 ? firstRead.future : secondRead.future;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    await tester.pumpWidget(MaterialApp(home: TorPage(controller: c)));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Вставить мосты'));
    await tester.tap(find.text('Вставить мосты'));
    await tester.pump();
    await tester.tap(find.text('Вставить мосты'));
    await tester.pump();

    secondRead.complete({'text': 'webtunnel newer result'});
    await tester.pumpAndSettle();
    firstRead.completeError(PlatformException(code: 'stale_clipboard_failure'));
    await tester.pumpAndSettle();

    expect(
      tester
          .widget<TextField>(find.byKey(const Key('tor-bridges')))
          .controller!
          .text,
      'webtunnel newer result',
    );
    expect(
      find.textContaining('Не удалось прочитать буфер обмена'),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
    c.dispose();
  });

  testWidgets('connect validation invalidates a pending clipboard failure', (
    tester,
  ) async {
    final c = TorFake();
    final clipboard = Completer<Map<String, dynamic>?>();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async =>
          call.method == 'Clipboard.getData' ? clipboard.future : null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    await tester.pumpWidget(MaterialApp(home: TorPage(controller: c)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Дополнительные параметры'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'not-a-port');
    await tester.ensureVisible(find.text('Вставить мосты'));
    await tester.tap(find.text('Вставить мосты'));
    await tester.pump();
    await tester.scrollUntilVisible(
      find.byKey(const Key('tor-connect')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key('tor-connect')));
    await tester.pumpAndSettle();
    expect(find.text('Порт должен быть от 1024 до 65535.'), findsOneWidget);

    clipboard.completeError(PlatformException(code: 'clipboard_unavailable'));
    await tester.pumpAndSettle();

    expect(find.text('Порт должен быть от 1024 до 65535.'), findsOneWidget);
    expect(
      find.textContaining('Не удалось прочитать буфер обмена'),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
    c.dispose();
  });

  testWidgets('clipboard failure after mode change is ignored', (tester) async {
    final c = TorFake();
    final clipboard = Completer<Map<String, dynamic>?>();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async =>
          call.method == 'Clipboard.getData' ? clipboard.future : null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    await tester.pumpWidget(MaterialApp(home: TorPage(controller: c)));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Вставить мосты'));
    await tester.tap(find.text('Вставить мосты'));
    await tester.pump();
    await tester.tap(find.byKey(const Key('tor-mode')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Snowflake').last);
    await tester.pumpAndSettle();

    clipboard.completeError(PlatformException(code: 'clipboard_unavailable'));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('Не удалось прочитать буфер обмена'),
      findsNothing,
    );
    expect(find.textContaining('Snowflake использует'), findsOneWidget);
    expect(tester.takeException(), isNull);
    c.dispose();
  });

  testWidgets('clipboard failure after Tor becomes busy is ignored', (
    tester,
  ) async {
    final c = TorFake();
    final clipboard = Completer<Map<String, dynamic>?>();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async =>
          call.method == 'Clipboard.getData' ? clipboard.future : null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    await tester.pumpWidget(MaterialApp(home: TorPage(controller: c)));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Вставить мосты'));
    await tester.tap(find.text('Вставить мосты'));
    await tester.pump();
    c.busy = true;
    c.notifyListeners();
    await tester.pump();

    clipboard.completeError(PlatformException(code: 'clipboard_unavailable'));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('Не удалось прочитать буфер обмена'),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
    c.dispose();
  });

  testWidgets('clipboard result after Tor page disposal is ignored', (
    tester,
  ) async {
    final c = TorFake();
    final clipboard = Completer<Map<String, dynamic>?>();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async =>
          call.method == 'Clipboard.getData' ? clipboard.future : null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    await tester.pumpWidget(MaterialApp(home: TorPage(controller: c)));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Вставить мосты'));
    await tester.tap(find.text('Вставить мосты'));
    await tester.pump();
    await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
    clipboard.completeError(PlatformException(code: 'clipboard_unavailable'));
    await tester.pump();

    expect(tester.takeException(), isNull);
    c.dispose();
  });

  testWidgets('stopping Tor explicitly selects direct connection', (
    tester,
  ) async {
    final c = TorFake();
    await tester.pumpWidget(MaterialApp(home: TorPage(controller: c)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Выключить Tor'));
    expect(c.calls.single.$1, 'direct');
    c.dispose();
  });
  testWidgets('pasted plain bridge selects the real bridge mode', (
    tester,
  ) async {
    final c = TorFake();
    await tester.pumpWidget(MaterialApp(home: TorPage(controller: c)));
    await tester.pumpAndSettle();
    final source =
        'Bridge 192.0.2.1:443 0123456789ABCDEF0123456789ABCDEF01234567';
    await tester.scrollUntilVisible(
      find.byKey(const Key('tor-bridges')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(find.byKey(const Key('tor-bridges')), source);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const Key('tor-connect')),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byKey(const Key('tor-connect')));
    await tester.pumpAndSettle();
    expect(c.calls.single.$2!['mode'], 'PLAIN_BRIDGES');
    expect(c.calls.single.$2!['bridges'], source);
    c.dispose();
  });
  testWidgets('Tor progress never shows 100 until native readiness', (
    tester,
  ) async {
    final c = TorFake()..percent = 100;
    await tester.pumpWidget(MaterialApp(home: TorPage(controller: c)));
    await tester.pumpAndSettle();
    expect(find.textContaining('99 %'), findsOneWidget);
    c.updatePhase('READY');
    await tester.pump();
    expect(find.text('Tor подключён · 100 %'), findsOneWidget);
    c.dispose();
  });
  testWidgets(
    'Snowflake starts with builtin configuration rather than stale WebTunnel line',
    (tester) async {
      final c = TorFake();
      await tester.pumpWidget(MaterialApp(home: TorPage(controller: c)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tor-mode')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Snowflake').last);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const Key('tor-connect')),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.byKey(const Key('tor-connect')));
      await tester.pumpAndSettle();
      expect(c.calls.single.$1, 'connectTor');
      expect(c.calls.single.$2!['mode'], 'SNOWFLAKE');
      expect(c.calls.single.$2!['bridges'], '');
      c.dispose();
    },
  );
}

import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nym_bar/services/storage/cache_store.dart';
import 'package:nym_bar/models/message.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sqlite3/open.dart';

DynamicLibrary _openSystemSqlite() => DynamicLibrary.open('libsqlite3.so.0');
void _initSqlite() {
  if (Platform.isLinux) {
    open.overrideFor(OperatingSystem.linux, _openSystemSqlite);
  }
}

void main() {
  test('reaction purge keeps public rows and removes private and orphan rows', () async {
    final factory = createDatabaseFactoryFfi(
      ffiInit: _initSqlite,
      noIsolate: true,
    );
    final database = await factory.openDatabase(inMemoryDatabasePath);
    final cache = CacheStore.forTesting(
      database,
      account: 'reaction-purge-test',
    );
    addTearDown(cache.close);
    await cache.initSchema();
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    Message message(String id, {String? sharedId, bool isPM = false}) =>
        Message(
          id: id,
          author: 'author',
          pubkey: 'pubkey',
          content: 'body',
          createdAt: now,
          nymMessageId: sharedId,
          isPM: isPM,
        );
    await cache.saveChannelMessages('channel', [
      message('public-message'),
      message('wire-message', sharedId: 'channel-shared-id'),
      message('collision-wire', sharedId: 'collision-id'),
    ]);
    await cache.savePmMessages('pm-peer', [
      message('private-message', isPM: true),
      message('private-wire', sharedId: 'collision-id', isPM: true),
    ], enabled: true);

    Future<void> save(String id) => cache.saveReactions(id, [
      [
        '+',
        [
          ['reactor', 'nym'],
        ],
      ],
    ]);

    await save('public-message');
    await save('channel-shared-id');
    await save('private-message');
    await save('collision-id');
    await save('orphaned-private-message');
    // Keep a transaction pending while purge is requested. The caller waits
    // for this work before clearing its data, so the full row pass must see it.
    final writeStarted = Completer<void>();
    final finishWrite = Completer<void>();
    final pendingWrite = cache.runInTransaction((txn) async {
      await cache.saveReactionsJson(
        'pending-private-message',
        '[["+",[]]]',
        txn,
      );
      writeStarted.complete();
      await finishWrite.future;
    });
    await writeStarted.future;

    // Mirror the controller's serialized DB pass. The private history and its
    // colliding shared ID must be removed even when reaction rows outlive PM LRU.
    final purge = pendingWrite.then((_) async {
      final privateIds = <String>{};
      final cachedPms = await cache.loadAllPmMessages();
      for (final messages in cachedPms.values) {
        for (final message in messages) {
          privateIds.add(message.id);
          if (message.nymMessageId != null) {
            privateIds.add(message.nymMessageId!);
          }
        }
      }
      final publicIds = <String>{};
      final cachedChannels = await cache.loadAllChannelMessages();
      for (final messages in cachedChannels.values) {
        for (final message in messages) {
          publicIds.add(message.id);
          if (message.nymMessageId != null) {
            publicIds.add(message.nymMessageId!);
          }
        }
      }
      publicIds.removeAll(privateIds);
      return cache.deleteReactionsExcept(publicIds);
    });
    finishWrite.complete();
    final removed = await purge;

    expect(removed, {
      'private-message',
      'collision-id',
      'orphaned-private-message',
      'pending-private-message',
    });
    expect((await cache.loadAllReactions()).keys.toSet(), {
      'public-message',
      'channel-shared-id',
    });
  });
}

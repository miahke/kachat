import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nym_bar/state/app_state.dart';

void main() {
  test('only changed reaction rows are materialized for persistence', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final app = container.read(appStateProvider.notifier);
    for (var i = 0; i < 2000; i++) {
      app.applyReaction(
        messageId: 'message-$i',
        emoji: '+',
        reactor: 'reactor',
        reactorNym: 'first',
        removed: false,
      );
    }
    final initial = app.reactionEntriesSince({});
    expect(initial.entries, hasLength(2000));
    expect(app.reactionEntriesSince(initial.revisions).entries, isEmpty);

    void react(String id, String nym) => app.applyReaction(
      messageId: id,
      emoji: '+',
      reactor: 'reactor',
      reactorNym: nym,
      removed: false,
    );
    react('message-0', 'first');
    react('message-1', 'changed');
    react('_optim_2', 'temporary');
    final delta = app.reactionEntriesSince(initial.revisions);
    expect(delta.entries, {
      'message-1': [
        [
          '+',
          [
            ['reactor', 'changed'],
          ],
        ],
      ],
    });

    // A later reaction is still dirty when an in-flight older write commits.
    react('message-1', 'after snapshot');
    final committed = {...initial.revisions, ...delta.revisions};
    expect(app.reactionEntriesSince(committed).revisions.keys, ['message-1']);
    expect(app.reactionEntriesSince({}).entries, hasLength(2000));
  });

  test('cached hydration and account resets do not reuse revisions', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final app = container.read(appStateProvider.notifier);

    void hydrate() => app.hydrateReactions({
      'shared-id': [
        [
          '+',
          [
            ['reactor', 'nym'],
          ],
        ],
      ],
    });
    hydrate();
    final initial = app.reactionEntriesSince({});
    expect(initial.entries.keys, ['shared-id']);
    app.reset();
    // Reset callers discard the database baseline too; an identity reset must
    // not be interpreted as explicit removal of every cached reaction.
    expect(app.reactionEntriesSince({}).entries, isEmpty);

    hydrate();
    expect(app.reactionEntriesSince({}).entries, initial.entries);
    expect(
      app.reactionEntriesSince({}).revisions['shared-id'],
      isNot(initial.revisions['shared-id']),
    );
  });

  test(
    'removing a reaction restored from SQLite before first flush is tracked',
    () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final app = container.read(appStateProvider.notifier);
      app.hydrateReactions({
        'restored-message': [
          [
            '+',
            [
              ['reactor', 'nym'],
            ],
          ],
        ],
      });
      // The controller seeds this baseline from reactionEntriesSince after hydrate.
      final persisted = app.reactionEntriesSince({}).revisions;
      app.applyReaction(
        messageId: 'restored-message',
        emoji: '+',
        reactor: 'reactor',
        removed: true,
      );
      expect(app.reactionEntriesSince(persisted).entries, {
        'restored-message': <dynamic>[],
      });
    },
  );

  test(
    'removing the final reactor emits a durable deletion and hydrates empty',
    () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final app = container.read(appStateProvider.notifier);

      app.applyReaction(
        messageId: 'cached-message',
        emoji: '+',
        reactor: 'reactor',
        reactorNym: 'nym',
        removed: false,
      );
      final initial = app.reactionEntriesSince({});
      final sqliteRows = <String, List<dynamic>>{
        'cached-message': initial.entries['cached-message']!,
      };
      final committed = {...initial.revisions};

      app.applyReaction(
        messageId: 'cached-message',
        emoji: '+',
        reactor: 'reactor',
        removed: true,
      );
      final deletion = app.reactionEntriesSince(committed);
      expect(deletion.entries, {'cached-message': <dynamic>[]});
      expect(deletion.revisions['cached-message'], 0);

      // CacheStore.saveReactionsJson treats [] as DELETE; acknowledge it only
      // after commit so a failed transaction can retry with the old baseline.
      for (final entry in deletion.entries.entries) {
        if (entry.value.isEmpty) {
          sqliteRows.remove(entry.key);
          committed.remove(entry.key);
        } else {
          sqliteRows[entry.key] = entry.value;
          committed[entry.key] = deletion.revisions[entry.key]!;
        }
      }
      expect(app.reactionEntriesSince(committed).entries, isEmpty);

      final restoredContainer = ProviderContainer();
      addTearDown(restoredContainer.dispose);
      final restored = restoredContainer.read(appStateProvider.notifier);
      restored.hydrateReactions(sqliteRows);
      expect(restoredContainer.read(appStateProvider).reactions, isEmpty);
    },
  );

  test(
    'readd during deletion commit is written after delete acknowledgement',
    () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final app = container.read(appStateProvider.notifier);
      app.applyReaction(
        messageId: 'racing-message',
        emoji: '+',
        reactor: 'reactor',
        removed: false,
      );
      final first = app.reactionEntriesSince({});
      final persisted = {...first.revisions};
      app.applyReaction(
        messageId: 'racing-message',
        emoji: '+',
        reactor: 'reactor',
        removed: true,
      );
      final deletion = app.reactionEntriesSince(persisted);
      expect(deletion.entries['racing-message'], isEmpty);

      // The delete committed while a newer add arrived. Removing the database
      // baseline makes that live add eligible for the next flush.
      app.applyReaction(
        messageId: 'racing-message',
        emoji: '+',
        reactor: 'reactor',
        removed: false,
      );
      persisted.remove('racing-message');
      expect(
        app.reactionEntriesSince(persisted).entries['racing-message'],
        isNotEmpty,
      );
    },
  );

  test('cache wipe clears canonical reaction state', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final app = container.read(appStateProvider.notifier);
    app.applyReaction(
      messageId: 'cached-message',
      emoji: '+',
      reactor: 'reactor',
      removed: false,
    );
    app.clearReactionCacheState();
    expect(container.read(appStateProvider).reactions, isEmpty);
    expect(app.reactionEntriesSince({}).entries, isEmpty);
  });

  test('unpersisted add/remove does not leave a deletion tombstone', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final app = container.read(appStateProvider.notifier);
    app.applyReaction(
      messageId: 'never-cached',
      emoji: '+',
      reactor: 'reactor',
      removed: false,
    );
    app.applyReaction(
      messageId: 'never-cached',
      emoji: '+',
      reactor: 'reactor',
      removed: true,
    );
    expect(app.reactionEntriesSince({}).entries, isEmpty);
  });
}

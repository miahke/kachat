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
    expect(
      app.reactionEntriesSince(committed).revisions.keys,
      ['message-1'],
    );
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
    expect(app.reactionEntriesSince(initial.revisions).entries, isEmpty);

    hydrate();
    expect(
      app.reactionEntriesSince(initial.revisions).entries,
      initial.entries,
    );
  });
}

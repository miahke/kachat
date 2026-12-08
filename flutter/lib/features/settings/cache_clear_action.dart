/// Serializes a confirmed cache wipe independently of the visible settings row.
/// The coordinator belongs to the settings screen state, so filtering or
/// collapsing that row cannot lose an in-flight operation or its callbacks.
class CacheClearCoordinator {
  bool _pending = false;
  bool get pending => _pending;

  Future<void> run({
    required Future<bool> Function() confirm,
    required Future<void> Function() clear,
    required void Function() onSuccess,
    required void Function(Object error) onFailure,
  }) async {
    if (_pending) return;
    _pending = true;
    try {
      if (!await confirm()) return;
      await clear();
      onSuccess();
    } catch (error) {
      onFailure(error);
    } finally {
      _pending = false;
    }
  }
}

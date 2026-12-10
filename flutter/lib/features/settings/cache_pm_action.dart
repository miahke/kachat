import 'package:flutter/material.dart';

import '../i18n/i18n.dart';

enum CachePmClearResult { cancelled, cleared, failed }

/// Confirms disabling decrypted PM storage, then disables it before clearing
/// existing data. A failed clear leaves caching disabled so it cannot resume
/// writing private messages while the old cache remains.
Future<CachePmClearResult> disablePmCacheAndClear({
  required Future<bool> Function() confirm,
  required bool Function() disableCacheIfCurrent,
  required Future<void> Function() clear,
}) async {
  if (!await confirm()) return CachePmClearResult.cancelled;
  if (!disableCacheIfCurrent()) return CachePmClearResult.cancelled;
  try {
    await clear();
    return CachePmClearResult.cleared;
  } catch (_) {
    return CachePmClearResult.failed;
  }
}

/// Retry only erases existing PM data; it has no path that enables caching.
Future<bool> retryPmCacheClear({
  required bool cachingEnabled,
  required Future<void> Function() clear,
}) async {
  if (cachingEnabled) return false;
  try {
    await clear();
    return true;
  } catch (_) {
    return false;
  }
}

class CachePmClearRetry extends StatelessWidget {
  const CachePmClearRetry({
    super.key,
    required this.cachingEnabled,
    required this.pending,
    required this.failed,
    required this.onRetry,
  });

  final bool cachingEnabled;
  final bool pending;
  final bool failed;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    if (cachingEnabled) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Text(
              tr(
                failed ? 'Could not clear cached private chats. Try again.' : 'Caching is off. Clear any cached private chats left on this device.',
              ),
            ),
          ),
          const SizedBox(width: 8),
          TextButton(
            key: const ValueKey('cachePmClearRetry'),
            onPressed: pending ? null : onRetry,
            child: Text(tr(pending ? 'Clearing…' : 'Clear now')),
          ),
        ],
      ),
    );
  }
}

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nym_bar/core/constants/storage_keys.dart';
import 'package:nym_bar/features/identity/biometric_secret_store.dart';
import 'package:nym_bar/features/identity/identity_vault.dart';
import 'package:nym_bar/services/storage/key_value_store.dart';
import 'package:nym_bar/services/storage/revocable_prefs.dart';

class _MemorySecureStore implements SecureStoreLike {
  final Map<String, String> values = {};
  final List<String> writes = [];
  final List<String> reads = [];
  String? failReadFor;
  String? failWriteAfter;

  @override
  Future<String?> get(String key) async {
    reads.add(key);
    if (key == failReadFor) throw StateError('injected read failure');
    return values[key];
  }

  @override
  Future<void> set(String key, String value) async {
    writes.add(key);
    values[key] = value;
    if (key == failWriteAfter) throw StateError('injected interrupted write');
  }

  @override
  Future<void> remove(String key) async {
    values.remove(key);
  }

  @override
  Future<void> wipeAll() async => values.clear();
}

class _RejectingMetadataStore extends KeyValueStore {
  _RejectingMetadataStore(super.prefs, this.rejectedKey, {this.rejectedValue});
  final String rejectedKey;
  final String? rejectedValue;

  @override
  Future<bool> setStringChecked(String key, String value) =>
      key == rejectedKey && (rejectedValue == null || value == rejectedValue)
      ? Future.value(false)
      : super.setStringChecked(key, value);
}

class _MemoryBiometricStore implements BiometricSecretStore {
  String? secret;
  int writeCount = 0;
  int deleteCount = 0;

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<BiometricKind> kind() async => BiometricKind.fingerprint;

  @override
  Future<String?> read() async => secret;

  @override
  Future<void> write(String value) async {
    writeCount++;
    secret = value;
  }

  @override
  Future<void> delete() async {
    deleteCount++;
    secret = null;
  }

  @override
  Future<bool> confirmPresence() async => true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Future<KeyValueStore> openPrefs() => KeyValueStore.open();

  test('preflight rejects ciphertext before secure or prefs writes', () async {
    final prefs = await openPrefs();
    final secure = _MemorySecureStore()
      ..values[IdentityVault.vaultKeys.first] = 'earlier plaintext'
      ..values[IdentityVault.vaultKeys.last] = 'enc:v1:partial';
    final vault = IdentityVault(prefs, secure, escrow: false);

    await expectLater(
      vault.enable(method: 'password', password: 'correct horse'),
      throwsA(isA<VaultPreencryptedSecretsException>()),
    );

    expect(secure.writes, isEmpty);
    expect(prefs.getString(StorageKeys.vaultSalt), isNull);
    expect(prefs.getString(StorageKeys.vaultCheck), isNull);
    expect(prefs.getBool(StorageKeys.vaultEnabled), isFalse);
  });

  test('read failure fails closed before secure or prefs writes', () async {
    final prefs = await openPrefs();
    final secure = _MemorySecureStore()
      ..values[IdentityVault.vaultKeys.first] = 'earlier plaintext'
      ..failReadFor = IdentityVault.vaultKeys.last;
    final vault = IdentityVault(prefs, secure, escrow: false);

    await expectLater(
      vault.enable(method: 'password', password: 'correct horse'),
      throwsA(isA<StateError>()),
    );

    expect(secure.writes, isEmpty);
    expect(secure.reads, IdentityVault.vaultKeys);
    expect(prefs.getString(StorageKeys.vaultSalt), isNull);
    expect(prefs.getString(StorageKeys.vaultCheck), isNull);
    expect(prefs.getBool(StorageKeys.vaultEnabled), isFalse);
  });

  test(
    'biometric preflight does not touch the global biometric slot',
    () async {
      final prefs = await openPrefs();
      final secure = _MemorySecureStore()
        ..values[IdentityVault.vaultKeys.first] = 'earlier plaintext'
        ..values[IdentityVault.vaultKeys.last] = 'enc:v1:partial';
      final biometric = _MemoryBiometricStore()..secret = 'existing owner key';
      final vault = IdentityVault(
        prefs,
        secure,
        escrow: false,
        biometric: biometric,
      );

      await expectLater(
        vault.enableBiometric(),
        throwsA(isA<VaultPreencryptedSecretsException>()),
      );

      expect(biometric.writeCount, 0);
      expect(biometric.deleteCount, 0);
      expect(biometric.secret, 'existing owner key');
      expect(secure.writes, isEmpty);
      expect(prefs.getString(StorageKeys.vaultSalt), isNull);
      expect(prefs.getBool(StorageKeys.vaultEnabled), isFalse);
      expect(prefs.getBool(StorageKeys.vaultBioProtected), isFalse);
    },
  );

  test('biometric preflight read failure preserves the global slot', () async {
    final prefs = await openPrefs();
    final secure = _MemorySecureStore()
      ..failReadFor = IdentityVault.vaultKeys[1];
    final biometric = _MemoryBiometricStore()..secret = 'existing owner key';
    final vault = IdentityVault(
      prefs,
      secure,
      escrow: false,
      biometric: biometric,
    );

    await expectLater(vault.enableBiometric(), throwsA(isA<StateError>()));

    expect(biometric.writeCount, 0);
    expect(biometric.deleteCount, 0);
    expect(biometric.secret, 'existing owner key');
    expect(secure.writes, isEmpty);
    expect(prefs.getString(StorageKeys.vaultSalt), isNull);
    expect(prefs.getBool(StorageKeys.vaultEnabled), isFalse);
    expect(prefs.getBool(StorageKeys.vaultBioProtected), isFalse);
  });

  test('normal enable encrypts plaintext identity secrets', () async {
    final prefs = await openPrefs();
    final secure = _MemorySecureStore()
      ..values[IdentityVault.vaultKeys.first] = 'identity secret';
    final vault = IdentityVault(prefs, secure, escrow: false);

    await vault.enable(method: 'password', password: 'correct horse');

    expect(vault.isEnabled, isTrue);
    expect(vault.isUnlocked, isTrue);
    expect(prefs.getString(StorageKeys.vaultSalt), isNotNull);
    expect(prefs.getString(StorageKeys.vaultCheck), startsWith('enc:v1:'));
    expect(secure.values[IdentityVault.vaultKeys.first], startsWith('enc:v1:'));

    final reopened = IdentityVault(prefs, secure, escrow: false);
    final restored = await reopened.unlock('correct horse');
    expect(restored[IdentityVault.vaultKeys.first], 'identity secret');
  });

  test(
    'interrupted first enable resumes using the original password',
    () async {
      final prefs = await openPrefs();
      final originals = {
        for (final key in IdentityVault.vaultKeys) key: 'secret:$key',
      };
      final secure = _MemorySecureStore()
        ..values.addAll(originals)
        ..failWriteAfter = IdentityVault.vaultKeys.first;
      final vault = IdentityVault(prefs, secure, escrow: false);
      await expectLater(
        vault.enable(method: 'password', password: 'correct horse'),
        throwsA(isA<StateError>()),
      );
      expect(vault.isEnabled, isTrue);
      expect(vault.isUnlocked, isFalse);
      expect(prefs.getBool(StorageKeys.vaultEnablePending), isTrue);
      expect(
        secure.values[IdentityVault.vaultKeys.first],
        startsWith('enc:v1:'),
      );
      expect(
        secure.values[IdentityVault.vaultKeys.last],
        originals[IdentityVault.vaultKeys.last],
      );
      secure.failWriteAfter = null;
      secure.writes.clear();
      final reopened = IdentityVault(prefs, secure, escrow: false);
      expect(await reopened.unlockForBackgroundWake(), isNull);
      await expectLater(
        reopened.unlock('wrong password'),
        throwsA(isA<StateError>()),
      );
      expect(secure.writes, isEmpty);
      final restored = await reopened.unlock('correct horse');
      expect(restored, originals);
      expect(reopened.isUnlocked, isTrue);
      expect(prefs.getBool(StorageKeys.vaultEnablePending), isFalse);
      for (final name in originals.keys) {
        expect(secure.values[name], startsWith('enc:v1:'));
      }
    },
  );

  test(
    'interrupted biometric enable keeps the original protected factor',
    () async {
      final prefs = await openPrefs();
      final key = IdentityVault.vaultKeys.first;
      final secure = _MemorySecureStore()
        ..values[key] = 'identity secret'
        ..failWriteAfter = key;
      final biometric = _MemoryBiometricStore();
      final vault = IdentityVault(
        prefs,
        secure,
        biometric: biometric,
        escrow: false,
      );
      await expectLater(vault.enableBiometric(), throwsA(isA<StateError>()));
      expect(vault.isEnabled, isTrue);
      expect(vault.biometricProtected, isTrue);
      expect(biometric.secret, isNotNull);
      expect(biometric.deleteCount, 0);
      secure.failWriteAfter = null;
      final reopened = IdentityVault(
        prefs,
        secure,
        biometric: biometric,
        escrow: false,
      );
      final restored = await reopened.unlockBiometric();
      expect(restored[key], 'identity secret');
      expect(biometric.writeCount, 1);
      expect(prefs.getBool(StorageKeys.vaultEnablePending), isFalse);
    },
  );

  test(
    'locked vault rejects secret writes instead of replacing ciphertext',
    () async {
      final prefs = await openPrefs();
      final key = IdentityVault.vaultKeys.first;
      final secure = _MemorySecureStore()..values[key] = 'identity secret';
      final vault = IdentityVault(prefs, secure, escrow: false);
      await vault.enable(method: 'password', password: 'correct horse');
      final encrypted = secure.values[key];
      final reopened = IdentityVault(prefs, secure, escrow: false);
      await expectLater(
        reopened.secretSet(key, 'replacement'),
        throwsA(isA<StateError>()),
      );
      expect(secure.values[key], encrypted);
    },
  );

  for (final metadataKey in [
    StorageKeys.vaultSalt,
    StorageKeys.vaultMethod,
    StorageKeys.vaultCheck,
    StorageKeys.vaultEnablePending,
    StorageKeys.vaultEnabled,
  ]) {
    test(
      'refused metadata write never encrypts a secret ($metadataKey)',
      () async {
        final prefs = _RejectingMetadataStore(
          await SharedPreferences.getInstance(),
          metadataKey,
        );
        final originals = {
          for (final key in IdentityVault.vaultKeys) key: 'secret:$key',
        };
        final secure = _MemorySecureStore()..values.addAll(originals);
        final vault = IdentityVault(prefs, secure, escrow: false);
        await expectLater(
          vault.enable(method: 'password', password: 'correct horse'),
          throwsA(isA<StateError>()),
        );
        expect(secure.values, originals);
        expect(secure.writes, isEmpty);
        expect(vault.isUnlocked, isFalse);
        expect(vault.isEnabled, isFalse);
      },
    );
  }

  test('queued writes cannot run after the account scope is revoked', () async {
    final prefs = RevocablePrefs(await SharedPreferences.getInstance());
    final secure = _MemorySecureStore();
    final vault = IdentityVault(KeyValueStore(prefs), secure, escrow: false);
    final queued = vault.secretSet(
      IdentityVault.vaultKeys.first,
      'stale secret',
    );
    prefs.revoke();
    await expectLater(queued, throwsA(isA<StateError>()));
    await vault.settledWrites;
    expect(secure.writes, isEmpty);
  });

  test(
    'failure to mark setup complete leaves encrypted data recoverable',
    () async {
      final prefs = _RejectingMetadataStore(
        await SharedPreferences.getInstance(),
        StorageKeys.vaultEnablePending,
        rejectedValue: 'false',
      );
      final originals = {
        for (final key in IdentityVault.vaultKeys) key: 'secret:$key',
      };
      final secure = _MemorySecureStore()..values.addAll(originals);
      final vault = IdentityVault(prefs, secure, escrow: false);
      await expectLater(
        vault.enable(method: 'password', password: 'correct horse'),
        throwsA(isA<StateError>()),
      );
      expect(vault.isEnabled, isTrue);
      expect(vault.enablePending, isTrue);
      expect(vault.isUnlocked, isFalse);
      final before = Map.of(secure.values);
      final reopened = IdentityVault(await openPrefs(), secure, escrow: false);
      expect(await reopened.unlock('correct horse'), originals);
      expect(reopened.enablePending, isFalse);
      expect(secure.values, before);
    },
  );

  test('authenticated unlock repairs a plaintext value after an unflushed write', () async {
    final prefs = await openPrefs();
    final name = IdentityVault.vaultKeys.first;
    final secure = _MemorySecureStore()..values[name] = 'identity secret';
    final vault = IdentityVault(prefs, secure, escrow: false);
    await vault.enable(method: 'password', password: 'correct horse');
    expect(vault.enablePending, isFalse);
    // Simulate process loss before the asynchronous secure-store write flushed.
    secure.values[name] = 'identity secret';
    final reopened = IdentityVault(prefs, secure, escrow: false);
    expect((await reopened.unlock('correct horse'))[name], 'identity secret');
    expect(secure.values[name], startsWith('enc:v1:'));
    expect(reopened.enablePending, isFalse);
  });
}

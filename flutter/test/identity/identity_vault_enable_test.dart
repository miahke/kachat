import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nym_bar/core/constants/storage_keys.dart';
import 'package:nym_bar/features/identity/biometric_secret_store.dart';
import 'package:nym_bar/features/identity/identity_vault.dart';
import 'package:nym_bar/services/storage/key_value_store.dart';

class _MemorySecureStore implements SecureStoreLike {
  final Map<String, String> values = {};
  final List<String> writes = [];
  final List<String> reads = [];
  String? failReadFor;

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
  }

  @override
  Future<void> remove(String key) async {
    values.remove(key);
  }

  @override
  Future<void> wipeAll() async => values.clear();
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

  test('biometric preflight does not touch the global biometric slot', () async {
    final prefs = await openPrefs();
    final secure = _MemorySecureStore()
      ..values[IdentityVault.vaultKeys.first] = 'earlier plaintext'
      ..values[IdentityVault.vaultKeys.last] = 'enc:v1:partial';
    final biometric = _MemoryBiometricStore()..secret = 'existing owner key';
    final vault = IdentityVault(prefs, secure,
        escrow: false, biometric: biometric);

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
  });

  test('biometric preflight read failure preserves the global slot', () async {
    final prefs = await openPrefs();
    final secure = _MemorySecureStore()
      ..failReadFor = IdentityVault.vaultKeys[1];
    final biometric = _MemoryBiometricStore()..secret = 'existing owner key';
    final vault = IdentityVault(prefs, secure,
        escrow: false, biometric: biometric);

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
}

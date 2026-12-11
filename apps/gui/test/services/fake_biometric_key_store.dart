// A stand-in for the sealed-key store behind BiometricUnlockService. The real
// store is the biometric_storage plugin (Android Keystore) or the Mac's
// Secure Enclave channel; neither has a Dart-side fake, so the service keeps
// the store behind the BiometricKeyStore interface and the tests use this.

import 'package:templar_wallet/services/biometric_unlock_service.dart';

/// Records every call and can be told to behave like a dismissed prompt, a
/// plugin failure (a lockout, say), or a file that vanished (Keystore key
/// invalidated by a new enrolment).
class FakeBiometricKeyStore implements BiometricKeyStore {
  String? sealed;
  BiometricAvailability available = BiometricAvailability.available;

  /// The next prompt (read or write) is dismissed by the user.
  bool cancelNext = false;

  /// The next prompt (read or write) throws this.
  Object? failNext;

  /// Delete throws.
  bool failDelete = false;

  int reads = 0;
  int writes = 0;
  int deletes = 0;

  /// The reason the last read was prompted with: null for the unlock
  /// wording, the gate's verb phrase at a confirmation.
  String? lastReason;

  @override
  Future<BiometricAvailability> availability() async => available;

  @override
  Future<String?> read({String? reason}) async {
    reads++;
    lastReason = reason;
    _maybeThrow();
    return sealed;
  }

  @override
  Future<void> write(String keyHex) async {
    writes++;
    _maybeThrow();
    sealed = keyHex;
  }

  @override
  Future<void> delete() async {
    deletes++;
    if (failDelete) throw StateError('delete failed');
    sealed = null;
  }

  void _maybeThrow() {
    if (cancelNext) {
      cancelNext = false;
      throw const BiometricUnlockCancelled();
    }
    final f = failNext;
    if (f != null) {
      failNext = null;
      throw f;
    }
  }
}

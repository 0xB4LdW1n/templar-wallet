# 0006 — Biometric unlock opens the vault and, on Android and macOS, confirms

**Status:** accepted, in force. Amended on 2026-12-11 (the confirmation
gates on Android, see the note at the end).

## Context

Typing a long app password on a phone at every launch is what makes people
pick short ones. A fingerprint is convenient, but a sensor pass proves less
than the password: anyone who can make the phone accept a finger gets past
it.

## Decision

- **Unlock.** Enabling biometric unlock exports the raw vault key from the
  engine (`export_vault_key`) and seals it behind the sensor; the next launch
  reads it back and opens the vault with `unlock_vault_with_key`, skipping
  the password. On Android the key is kept by the vendored
  `biometric_storage` plugin (`apps/gui/packages/biometric_storage`) in a
  file the Keystore encrypts, with a class-3 biometric required for every
  decrypt; on macOS it is sealed to a Secure Enclave key (Touch ID).
  Enrolling a new fingerprint invalidates the key and switches the feature
  off. Details: `apps/gui/lib/services/biometric_unlock_service.dart`.
- **Confirmation gates.** On Android and on macOS the sensor can stand in
  for the app password at every confirmation gate: signing, sharing wallet
  data, revealing a recovery phrase or a private key. The gate prompts as it
  opens and again from "Use fingerprint" / "Use Touch ID"; the sealed key is
  read behind the same per-use class-3 check and proven by the engine
  (`verify_vault_key`) without opening a session. On Android the
  confirmation prompt asks for an explicit confirm step
  (`confirmationRequired`), so a passive class-3 sensor (face) cannot
  confirm a signature with a glance. It is on once biometric unlock is on;
  the Settings switch "Also confirm with fingerprint" / "… with Touch ID"
  turns it off. The password always works too, and a dismissed or failed
  prompt leaves the password field in charge. Windows and Linux have no
  sensor path and always ask for the password.
- **The vault's key derivation is not weakened for phones.** New vaults use
  the same Argon2id parameters on every platform; biometric unlock is the
  answer to the slow unlock, not a cheaper KDF.

## Consequences

- With biometric unlock on (and the confirmation switch left on), a
  signature on Android or macOS needs the enrolled user's biometric and an
  explicit act — a touch, or a face match plus the system's Confirm — or the
  app password. Nothing is signed without one of them (CLAUDE.md, rule 3).
- Anyone who can make the phone accept a biometric can sign from an unlocked
  app. That is the trade the owner chose for phones; the switch in Settings
  takes it back for users who want the password at every gate.
- Losing the enrolled fingerprints only costs the shortcut; the password
  still opens the vault and confirms.

## Note — 2026-12-11: the Android rule reversed

Until this date Android kept asking for the password at every confirmation
gate, and only the Mac let Touch ID stand in. The owner reversed that for
Android: a transaction can be signed with the fingerprint, not only with the
password, and the fingerprint is the alternative at every password
confirmation of the app.

The security properties the Mac-only rule protected still hold on Android,
because nothing about the sealed key changed — only which gates may read it:

- **A class-3 biometric on every use.** The Keystore key is created with
  `setUserAuthenticationRequired(true)` and, on Android 11+,
  `setUserAuthenticationParameters(0, AUTH_BIOMETRIC_STRONG)` (before 11,
  a validity of `-1`): no validity window, no device PIN or pattern in place
  of the sensor. The decrypt cipher is bound to the prompt through a
  `CryptoObject`, so the key cannot leave the Keystore without a pass for
  that very read. Options: `_PluginKeyStore._options` in
  `biometric_unlock_service.dart`; enforcement: `BiometricStorageFile.kt`
  and `BiometricStoragePlugin.kt` in the vendored plugin, unchanged.
- **Keystore-bound key, invalidated by a new enrolment.** A new fingerprint
  invalidates the Keystore key; the plugin then drops the file, the read
  answers nothing, and the service switches the feature off and says why.
- **The proof is the engine's.** Dart only carries the key from the
  Keystore to `verify_vault_key`; the engine decides whether it opens this
  vault (CLAUDE.md, rule 2). A key that no longer matches switches the
  feature off.
- **An explicit confirmation.** The confirmation prompt keeps
  `confirmationRequired` on; a fingerprint touch is itself explicit.

The plugin's native code was not changed: only the prompt's words and that
flag differ between the unlock prompt and the confirmation prompt, and both
are per-call options the plugin already takes.

What only a device can check (the work was tested with mocks): the
confirmation prompt's copy ("Confirm to sign", "Use app password"); one
prompt per confirmation, with no reuse of an earlier pass; that a new
fingerprint enrolment turns the feature off at the next gate; that a
class-3 face device shows the system's Confirm button before the gate
passes; that the prompt does not trip auto-lock; and that a lockout shows
the system's message under the password field.

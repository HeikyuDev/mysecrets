<p align="center">
  <img src="img/logo.png" alt="mySecrets logo" width="180" />
</p>

<h1 align="center">mySecrets</h1>

<p align="center">
  Your passwords, your device, your secrets.
  <br/>
  A <b>local-first</b> password manager for Android — encrypted vault on your phone,
  <b>zero network</b>, offline by design.
</p>

<p align="center">
  <img src="img/banner.png" alt="mySecrets banner" width="640" />
</p>

Your passwords live in an **encrypted vault on your device**: AES-GCM encryption,
Argon2id key derivation from your master passphrase, and hardware-backed key
storage. Nothing ever leaves your phone.

## Why

Two problems kill password hygiene for most people: reusing the same password
everywhere, and forgetting which password goes where. mySecrets solves both
locally — a trusted vault, strong generation on tap, and rotation reminders —
without trusting any cloud.

## Features

| Feature | How it works |
|---------|--------------|
| Encrypted local vault | AES-GCM payload, KEK-wrapped DEK in secure storage |
| Credentials | Add, search, view, copy, edit and delete |
| Generator | Passwords (length, character classes) and passphrases, with entropy |
| Quick unlock (optional) | Biometrics or a 6-digit PIN; the master passphrase always works too |
| Auto-lock | When the app leaves the screen or after 60 s without activity |
| Encrypted backup | Export and import a `.mysenc` file from Settings |
| Rotation reminders | Badge in the list plus a system notification |
| Zero network | The release manifest requests no `INTERNET` permission (guard-tested) |

### Known limitations

- Rotation notifications are posted when the vault is unlocked, not while the
  app is closed. Scheduling them would store platform names in plaintext.
- A copied password is cleared after 30 seconds if the app is open. Android
  does not let background apps read the clipboard, so otherwise it is cleared
  the next time you open mySecrets.
- Not yet validated on a real device: biometrics, notifications, file picker.

## Security model

```
Master passphrase ──Argon2id──> KEK ──wraps──> DEK ──AES-GCM──> vault data
```

The local vault stores its salt next to the wrapped DEK, and the Argon2id
parameters are app constants. `.mysenc` backups carry their salt and parameters
in a versioned header.

The database stores each credential as one encrypted blob. Only the random id,
the timestamps and the rotation interval are outside it.

- Forgetting the master passphrase means **the data is gone** — on purpose.
  No backdoors, no reset, no recovery keys.
- Exporting asks for the master passphrase and checks it first, so a typo cannot
  produce a backup you cannot open. The file is as strong as that passphrase.
- Screenshots are blocked, copied passwords are marked as sensitive, and Android
  cloud backup is disabled.
- Key derivation runs off the UI thread.

### Quick unlock

After setup you can enroll a **6-digit PIN**. A copy of the DEK is then kept in
storage encrypted with a Keystore/Keychain key.

- The PIN or biometric check is enforced **by the app**, not by the OS. Someone
  with full control of the unlocked device (root) could bypass it. For the
  strictest setup, skip quick unlock and use only the master passphrase.
- The PIN is verified against a salted PBKDF2 hash. Each wrong attempt doubles
  the wait, up to 64 seconds, and the count survives restarts. After 10 wrong
  PINs in a row, only biometrics or the master passphrase work.
- Locking wipes the DEK and closes every open screen.

## Quick path

```bash
# 1. Clone and fetch dependencies
git clone https://github.com/HeikyuDev/mysecrets.git
cd mysecrets
flutter pub get

# 2. Run the test suite and static analysis
flutter test
flutter analyze

# 3. Launch on a device or emulator
flutter run
```

> **Note:** to build with plugins on Windows, enable Developer Mode
> (`start ms-settings:developers`) so symlinks are allowed.

## Project layout

| Path | Role |
|------|------|
| `lib/vault/crypto/` | Argon2id KDF, AES-GCM cipher, versioned vault header, CSPRNG |
| `lib/vault/keys/` | Key manager, wrapped-DEK secure storage |
| `lib/vault/vault_service.dart` | Lock/unlock lifecycle + ciphertext-only CRUD |
| `lib/vault/export/` | `.mysenc` export / restore |
| `lib/generator/` | CSPRNG password + passphrase generation, entropy meter |
| `lib/reminders/` | Rotation policy math, reminder service, OS adapter (POST_NOTIFICATIONS) |
| `lib/access/` | Gate controller, PIN hashing and backoff, quick-unlock DEK store, biometric port, auto-lock |
| `lib/data/` | Drift (SQLite) schema — encrypted credential blob plus id, timestamps and rotation interval |
| `lib/app/` + `lib/ui/` | `VaultController` state, screens and shared widgets |
| `test/` | Unit, integration, widget, and zero-network guard tests |

## Stack

Flutter 3.47 (Dart) · drift (SQLite) · pointycastle (Argon2id + AES-GCM) ·
flutter_secure_storage (hardware-backed keys) · local_auth (biometric gate) ·
flutter_local_notifications (rotation reminders) ·
file_picker (backup files)

## Roadmap

1. ~~`secure-access` — biometric + PIN gate, auto-lock~~ ✅ shipped
2. ~~`renewal-reminders` — OS notification adapter on top of the due engine~~ ✅ shipped
3. Real-device validation pass (biometrics, notifications, file picker)

Each capability is planned as a spec (proposal → spec → design → tasks) before
implementation. vault-core, the encrypted storage engine, is already built.

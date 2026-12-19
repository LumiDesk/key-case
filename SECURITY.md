# Security policy

KeyCase is a local-first Android password manager and TOTP authenticator.
There is no account, vendor cloud, analytics, or telemetry. Network access is
limited to the user-triggered GitHub release check and optional backups to a
WebDAV server the user configures.

## Reporting a vulnerability

Please use GitHub's **private security advisory** flow for
[LumiDesk/keycase](https://github.com/LumiDesk/keycase/security/advisories/new)
instead of a public issue. Include:

- the affected version (`Settings → About` shows it),
- reproduction steps,
- the impact you believe it has.

Do not include real vault data, master passwords, or TOTP secrets in a report.
Use a freshly created test vault.

## Threat model

Protected against:

- someone who obtains the encrypted `vault.kcv` file without the master
  password or an enrolled biometric credential;
- a malicious backup, Aegis export, or image file that tries to exhaust memory
  or crash the app during import (hard import cap enforced by a streaming SAF
  reader before allocation, bounded KDF/scrypt parameters, header/payload size
  caps, images downsampled to 256 px);
- accidental plaintext persistence: secrets are not written to logs,
  preferences, caches, or temporary files;
- WebDAV credentials at rest: URL, username, app password and any private-HTTP
  confirmation are encrypted together by a dedicated non-exportable Android
  Keystore AES-256-GCM key; preferences contain only non-secret state;
- malicious or malformed WebDAV responses: bounded listing/download sizes, strict
  file-name parsing, no redirect following, no trust in server-provided href
  targets, normal TLS validation, and HTTP limited to explicitly confirmed
  localhost/private-network hosts;
- screenshots and screen recording: `FLAG_SECURE` is on by default and can be
  disabled in Settings;
- clipboard residue: copied passwords and codes are cleared after 60 seconds when
  the clipboard still contains the value KeyCase wrote (on by default).

Not protected against:

- a rooted or otherwise compromised device, a malicious keyboard/IME, or an
  attacker who can read the app's memory while it is unlocked;
- an attacker who can execute code with the app's UID: the Keystore key is
  protected by the Android Keystore but is not cryptographically bound to a
  biometric prompt; the prompt is enforced by the app layer;
- code with the app's UID or root access while unlocked can use the WebDAV
  credential alias; the alias is not user-authentication-bound;
- a forgotten master password (there is no recovery key);
- metadata visible to a backup provider (file names, sizes and timestamps; the
  content itself is encrypted);
- a WebDAV server deleting, corrupting or denying access to backups; KeyCase does
  not provide server-side durability guarantees, and automatic upload runs only
  while the app is running and unlocked;
- a user who forgets the master password used for an older backup after changing
  the master password; old backups remain encrypted under the password in use at
  the time and are not automatically deleted;
- the update check beyond normal Android TLS validation. The request goes only
  to `api.github.com` and is only made after the user taps the button;
- private-network HTTP exposure: HTTP sends Basic credentials in clear text to
  the WebDAV host, so it is limited to localhost/private-network hosts, requires
  an explicit warning confirmation and is never used for public addresses.

## Vault format and cryptography

The on-disk format is `KCV1` (`formatVersion 1`) with a `schemaVersion 2`
payload, implemented in
[`lib/app/vault/vault_container.dart`](lib/app/vault/vault_container.dart).
Argon2id (64 MiB, 3 iterations, p=2 by default) derives a password key from the
master password and the per-vault salt. That key wraps a random 256-bit vault
key with AES-256-GCM. The payload is gzip-compressed JSON encrypted with the
vault key; the vault id is bound as AAD, and the ciphertext carries a 16-byte
GCM tag. KDF parameters are stored in the container header, but are bounded
before use. Each item carries exactly one of `login` or `totp`; there are no
top-level credential fields.

Biometric unlock is an additional copy of the vault key encrypted by a
non-exportable Android Keystore key. The copy is bound to the vault id; a stale
copy from another vault is cleared on the next read. The system
`BiometricPrompt` gates the app flow, but the Keystore key itself is not
authentication-bound; the master password is always available as fallback.

The local automatic snapshots, manual exports and WebDAV uploads are the same
encrypted container, not a plaintext export.

## WebDAV backup

WebDAV is optional and disabled by default. The configured server URL,
username, app password and private-HTTP confirmation are encrypted with an
Android Keystore AES-256-GCM key under a separate alias from biometric vault
unlock. The alias is not invalidated by changing the master password or
restoring a backup. The app reads it only after the vault is unlocked; locking,
disconnecting or deleting the vault clears the in-memory reference, and
disconnect/deletion also removes the stored credentials. Credentials are never
included in preferences, logs, UI error text or backup files.

HTTPS uses the platform trust store and normal hostname verification. HTTP is
accepted only for `localhost`, `.localhost`, `.local`, `.home.arpa`, loopback,
RFC1918 private networks, link-local addresses, `100.64.0.0/10`, IPv6 loopback,
unique-local and link-local literals; public HTTP is rejected. A private HTTP
URL requires an explicit warning confirmation before the first request and
again if the URL changes. Redirects are rejected outright, so credentials are
never forwarded to another origin. The app only reads, downloads and prunes
strictly named `keycase-*.kcbak` files under the configured `KeyCase/` folder;
it never follows server-provided href targets. Listing responses are capped at
4 MiB/1,000 entries, downloads at the container size limit, and requests have
timeouts and cancellation.

Uploads are `.kcbak` ciphertext copies. After a PUT, KeyCase verifies the file
exists and matches the uploaded size when the server reports it. Automatic
upload is single-flight, coalesces to the latest vault revision, runs only
while KeyCase is unlocked and never blocks local vault saves. Failed automatic
uploads remain pending for a later unlock/foreground/change trigger; auth/policy
failures pause automatic uploads instead of retrying in a tight loop.

Changing the master password generates a new random vault key, wraps it with
the new password key, and re-encrypts the payload. A copy of an older backup
combined with the old password therefore cannot decrypt future data. The
biometric-enrolled key is invalidated and must be enabled again after a
password change.

## Supported versions

Security fixes are applied to the latest release on `main`. Older APKs are not
maintained.

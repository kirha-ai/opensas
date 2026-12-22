# Encrypted datasets in OpenSAS

See the [dataset options](sas7bdat-aes.md#dataset-options) for usage and
the [regression tests](sas7bdat-aes-testing.md) for coverage.

## 1. Design constraints

1. **Compatibility.** A reader must recover the same rows and metadata with
   the supplied key. Two writers may produce different file bytes.
2. **Existing plaintext paths stay compatible.** Plain files gain no mandatory
   credential. The plain writer now embeds metadata in the standard 64-bit
   layout and still emits the existing `.labels` sidecar for plain directory
   output.
3. **Credentials are request-scoped.** No raw key is stored in `Dataset`, a
   libref, or a process-global cache. A later missing or different key must not
   reuse an earlier successful open.
4. **Fail before work.** Missing keys, wrong keys, unsupported variants, and
   malformed envelopes fail before rows are exposed or a target is touched.
5. **No plaintext residue.** Decryption is in memory only; no decrypted copy is
   written as a sidecar, temporary file, log, or diagnostic.
6. **Standard primitives only.** AES, hashes, and PBKDF2 come from Zig's
   standard library. No local Rijndael/SHA/PBKDF2 implementation.
7. **Portable.** The format is handled by byte-level logic and standard crypto
   primitives; no operating-system crypto service is required.

## 2. Module ownership

| Module | Owns | Does not own |
| --- | --- | --- |
| `src/sas7bdat.zig` | Key-aware `read`/`write`, clear-header encryption detection, standard 64-bit layout, metadata, page encryption/decryption, error classification | SAS option syntax; libref resolution; log wording |
| `src/sas7bdat_crypto.zig` | `Credential`, AES/AES2 KDF, page-key derivation, AES-256-CBC page operation, zeroization, known-vector tests | Quoted-token parsing; librefs; diagnostics |
| `src/io.zig` | `EncryptionIntent`, `parseEncryptionOptions`, `stripEncryptionOptions`, key-aware read/write wrappers, dataset-option integration | Cipher internals; retaining credentials in a libref |
| `src/exec.zig` | `Library` output-intent map, loaded-encrypted tags, failed-attempt dedup, cleanup on replacement/run end | Keeping keys in `Dataset` |
| `src/main.zig` | Pre-read credential extraction, cache guard, sidecar policy, end-of-run writer, blocked-output handling, diagnostics | Cryptographic decisions |
| `src/dataset.zig` | A non-key `write_blocked` fail-closed marker | Key material |
| Source `test` blocks | Invented-data AES/AES2 fixtures, KDF vectors, metadata round trips, option/cache/failure paths | Vendor bytes or private fixtures |

The cryptographic module imports only the standard library and plain data
structures, so the format boundary is unit-testable without the lexer or I/O
layers.

## 3. API

```zig
pub const Error = error{
    NotSas7bdat,
    Unsupported,
    OutOfMemory,
    Damaged,
    KeyRequired,
    WrongKey,
    UnsupportedEncryption,
    PasswordRequired,
};

pub const Encryption = enum { none, aes, aes2 };

pub const OpenOptions = struct {
    credential: ?*const Credential = null,
};

pub const WriteOptions = struct {
    encryption: Encryption = .none,
    credential: ?*const Credential = null,
};

pub fn read(a: Allocator, bytes: []const u8, name: []const u8) Error!*Dataset;
pub fn readWithOptions(a: Allocator, bytes: []const u8, name: []const u8, opts: OpenOptions) Error!*Dataset;
pub fn write(a: Allocator, ds: *const Dataset) Error![]u8;
pub fn writeWithOptions(a: Allocator, ds: *const Dataset, opts: WriteOptions) Error![]u8;
```

The file's marker selects the read variant; `WriteOptions.encryption` is an
intent, not a read-time override. The error classes mean:

- `KeyRequired`: the file is encrypted and no credential was supplied, or an
  encrypted write was requested without a credential.
- `WrongKey`: the supplied key failed page/schema validation, or an encrypted
  page failed after decryption. There is no independent verifier.
- `PasswordRequired`: the clear header carries a non-default READ/WRITE/ALTER
  password check block, which is not supported.
- `UnsupportedEncryption`: an encryption marker outside the supported AES/AES2
  set.
- `Unsupported`: an unsupported layout or feature (for example big-endian
  pages, or a writer request with no variables).
- `Damaged`/`NotSas7bdat`: the clear file structure is invalid or truncated.

`Credential` owns a 1–64-byte key buffer. The parser canonicalizes the option
value before constructing it; `deinit` zeroes the buffer; the crypto layer
receives canonical bytes. Quoted values preserve case, unquoted values are
uppercased.

## 4. Read path

1. `readWithOptions` inspects the clear header and detects plain, AES, AES2, or
   an unknown marker before schema decoding.
2. Plain files use the existing zero-copy reader.
3. Encrypted files require a credential (`KeyRequired` otherwise). An unknown
   marker returns `UnsupportedEncryption`; a non-default password check block
   returns `PasswordRequired`.
4. Page bounds and lengths are checked; the page key and per-page IV are
   derived from the credential and salts.
5. Pages are decrypted into a temporary plaintext image, and the page number
   (XOR page mask), page type, block/subheader counts, row length/count, and
   schema are validated before rows are built.
6. The schema/row parser runs with `copy_strings=true`, so every string the
   `Dataset` retains is owned by its arena rather than the temporary image.
7. The temporary image, page key, and derivation scratch are wiped on every
   exit path. The resulting observations remain plaintext in process memory
   while the step runs.
8. A wrong key or malformed encrypted page returns `WrongKey`; truncation or
   clear-structure damage returns `Damaged`. No CSV/XPT/plaintext fallback is
   attempted, and no rows are exposed before validation.

The reader checks the structure of the decrypted data. These checks do not
authenticate the contents or guarantee detection of changes to a row.

## 5. Write path

1. A DATA-step output option list is parsed after the step. `runStep` captures
   an `EncryptionIntent` (algorithm, credential, blocked) and strips the
   `encrypt=`/`encryptkey=` tokens before the general dataset-option pass.
2. The intent is stored in the per-run `Library`, keyed by the canonical
   member name. A blocked intent marks the dataset `write_blocked`; it is never
   written.
3. `writeWithOptions` builds the complete standard 64-bit/a1=4 image in memory:
   a MIX metadata page plus DATA pages, with the standard schema subheaders and
   in-file dataset/variable metadata. If encryption is requested, it derives
   the page key/IV and encrypts each page in place.
4. Only after the complete encrypted image is ready does `writeMemberWithIntent`
   write the target. Key/encryption failures leave an existing target
   untouched. The current writer writes the completed ciphertext directly;
   filesystem I/O errors after serialization are not made atomic (this is the
   existing plain-writer behavior).
5. An encrypted directory member writes only the encrypted `.sas7bdat`; it
   does not call `writeCsv` or `labelSidecar`. XPORT targets and file-target
   librefs are rejected for encryption. A non-DATA output path that receives
   `ENCRYPT=` fails loudly and sets `write_blocked` instead of writing plaintext.
6. `writeLibOutputs` consumes the intent, skips blocked members, and wipes any
   remaining intents at run end. A later step that re-creates a member replaces
   the intent; a superseded intent is deinitialized.

## 6. Access and cache rules

`main.loadLibInputs` extracts the member's parenthesized options before reading
bytes. A member reference carries its own credential; the preload and per-step
passes share the same option parser.

- On a successful encrypted open, the `Library` records a SHA-256 tag of the
  credential for the canonical member. A later reference to that cached member
  must present a key with the same tag; a missing or different key fails before
  the cached dataset is used.
- The raw credential is not stored in the `Library` entry. The tag is
  non-reversible, but it is not a process-keyed digest; it is an in-process
  reuse guard, not an on-disk authentication scheme.
- Missing/wrong-key attempts are recorded by member and credential tag so the
  loader's up-front and per-step passes report the same attempt once. A
  different key has a different tag and is still tried.
- `putInput` clears a member's output intent and loaded-credential tag when the
  member is replaced.
- Encrypted inputs never apply a plaintext `.labels` sidecar and never fall
  back to a same-name `.csv` or `.xpt`. Plain inputs retain the existing
  sidecar behavior.

## 7. Option parsing and canonicalization

`parseEncryptionOptions` scans top-level `name=` pairs and skips parenthesized
values of other options, so a nested `encryptkey=` inside a `where=(...)` is
not mistaken for the member's key. It:

- accepts `ENCRYPT=AES`, `AES2`, `NO`, or `NONE`; rejects `YES`;
- accepts quoted key values with exact case, and unquoted SAS names uppercased;
- enforces 1–64 bytes, nonblank, NUL-free;
- requires a key for AES/AES2 output (otherwise the intent is blocked);
- treats a key without `ENCRYPT=` as input-only/ignored for output;
- reports no key bytes in diagnostics.

`stripEncryptionOptions` removes only the top-level encryption options for the
supported DATA-step output path and preserves other options and their nested
content. `applyDatasetOptionsObs` consumes input `encryptkey=` (the loader
already supplied it) and fails/marks `write_blocked` for output encryption on
paths that cannot honor it.

Macro expansion occurs before this parser. The implementation accepts
literal quoted/unquoted values; general function/expression syntax in
`ENCRYPTKEY=` is not evaluated.

## 8. Cryptographic details

The [file layout](sas7bdat-aes.md#file-layout) describes the fields used by
the reader and writer. The implementation follows these steps.

- NUL-pads the canonical credential (`P`) to 64 bytes;
- derives `K0 = PBKDF2-HMAC-SHA1(P, salt="", 1200, 64)` and
  `B = AES-256-CBC-encrypt(K0[0:32], IV=01..10, P)` with no padding;
- derives the legacy page key with PBKDF2-HMAC-SHA1 using the
  creation-timestamp salt (1200 iterations, 32 bytes) and IV `01..10`;
- derives the AES2 page key with PBKDF2-HMAC-SHA256, the 16-byte salt from the
  AES2 header field, 10000 iterations and 32 bytes, with the field's first 16
  bytes as the IV;
- uses AES-256-CBC with no padding and resets the IV for each page;
- writes an AES2 IV/salt from OS randomness via Zig 0.16's `std.Io` random
  support;
- uses `std.crypto.secureZero` for owned key/scratch material;
- never adds an authentication tag or a private MAC.

There is no independent `ENCRYPTKEY=` verifier. Wrong-key detection is
structural (page number/type/counts, schema, and row-shape validation), so a
structurally valid payload change is not detectable.

The writer emits the standard 64-bit/a1=4 layout: header size = page size
(minimum 8192), a clear header with the encryption marker at 0x140 and the
AES2 field at 0x7c, a MIX metadata page carrying the standard subheaders, and
DATA pages. The 32-bit layout is read-only. Plain directory output keeps the
`.labels` sidecar; encrypted output does not.

## 9. Diagnostics

Missing, wrong, or invalid keys are user errors (D-009 exit 1) and write no
member. Unsupported valid features — `ENCRYPT=YES`, unknown encryption/layout
variants, password-protected members, and non-DATA output encryption — are
D-009 gaps (exit 2) and also write no member. The implementation does not
include key bytes in diagnostics. Representative messages:

| Condition | Diagnostic |
| --- | --- |
| Encrypted member, no key | `cannot load X: ENCRYPTKEY= is required for this encrypted member` |
| Encrypted member, wrong key | `cannot load X: the ENCRYPTKEY= value is not correct` |
| Password-protected member | `cannot load X: READ/WRITE/ALTER password-protected encrypted members are not supported` |
| Unknown marker | `cannot load X: this encryption variant is not supported` |
| Unsupported output path | `dataset option encrypt= is only supported on a DATA statement's output data set` |
| Missing output key | `ENCRYPTKEY= is required when ENCRYPT=AES or ENCRYPT=AES2` |
| Unsupported `ENCRYPT=YES` | `ENCRYPT=YES uses SAS proprietary encryption, which is not supported; use ENCRYPT=AES or ENCRYPT=AES2` |
| Invalid key length/content | `Invalid ENCRYPTKEY= value; ...` (without the value) |

The loader reports a damaged/truncated member with the existing "damaged or
truncated" class; missing/wrong credentials use the distinct messages above.
The up-front and per-step loader passes share a per-attempt failure record so a
single missing/wrong-key attempt is reported once.

## 10. Scope

See [implementation limits](sas7bdat-aes-gaps.md) for supported layouts,
output paths and filesystem error handling.

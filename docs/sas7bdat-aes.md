# Reading and writing encrypted SAS datasets

OpenSAS supports `ENCRYPT=AES` and `ENCRYPT=AES2` for standalone,
uncompressed 64-bit little-endian `.sas7bdat` files.

## Dataset options

- **Write** a dataset with a DATA step. Specify `ENCRYPT=AES` or
  `ENCRYPT=AES2` and supply `ENCRYPTKEY=` on the output dataset.
- **Read** an encrypted dataset by supplying `ENCRYPTKEY=` on each input
  reference. OpenSAS reads the encryption variant from the file header.
- **Sort in place** with `PROC SORT DATA=lib.member(ENCRYPTKEY=...)`.
  A successful sort keeps the original AES or AES2 setting. A different
  `OUT=` member is a separate, unencrypted dataset.
- **Choose a key** between 1 and 64 bytes. Quoted values preserve case and
  can contain spaces. OpenSAS converts unquoted names to uppercase.
  Empty and all-blank values are invalid.

A missing or incorrect key stops the read. OpenSAS does not reuse an earlier
successful read or fall back to a CSV file. Keep real keys out of source
control, command lines and logs.

## Output and errors

The writer stores labels, formats and informats in the encrypted dataset.
Use a directory libref for encrypted output. OpenSAS keeps WORK in memory
and rejects encryption requests there. An invalid key or dataset option
leaves the old file in place. After a successful encrypted replacement,
OpenSAS removes any old CSV and label files for that member.

Invalid or missing keys produce exit code 1. Unsupported protection modes
and unsupported output paths produce exit code 2. See the
[diagnostics](sas7bdat-aes-architecture.md#9-diagnostics) and
[implementation limits](sas7bdat-aes-gaps.md) for details.

## File layout

**Clear header and pages.** In the target layout the file header is clear
and every page is encrypted in full. The clear header's 8-byte encryption
marker is at file offset 0x140 (320): `AES     ` for `ENCRYPT=AES`, `AES2    `
for `ENCRYPT=AES2`; unencrypted files have zeroes there. AES2 additionally uses
a 32-byte field at file offset 0x7c: bytes 0–15 are the page IV and bytes 16–31
are the salt. The clear header also carries the password-check block and the
page mask. A page's page number, page type, block count, subheader count,
subheaders, schema strings, and rows are all ciphertext. After decryption the
reader validates the page number (XOR the page mask), page type, block and
subheader counts, row length/count, and schema before constructing rows. In
the target 64-bit layout, page type is at page+32, block count at +34,
subheader count at +36, and the subheader-pointer array at +40 (24 bytes per
entry); MIX-page rows begin at `align8(40 + nsub*24)`.

**Key derivation and cipher.**

- The credential bytes are NUL-padded to 64 bytes (`P`).
- `K0 = PBKDF2-HMAC-SHA1(P, salt="", 1200, 64)`.
- `B = AES-256-CBC-encrypt(K0[0:32], IV=01..10, P)` with no padding.
- AES (legacy): the salt is the big-endian signed 64-bit integer floor of the
  file's creation timestamp at offset 0xa8; the page key is
  `PBKDF2-HMAC-SHA1(B, salt, 1200, 32)` and the page IV is `01..10`.
- AES2: the page key is `PBKDF2-HMAC-SHA256(B, salt, 10000, 32)`, the salt is
  field[16:32], and the page IV is `field[0:16]`.
- Each page is AES-256-CBC with no padding and the IV reset for that page.

**Numeric values.** Both plain and encrypted files preserve ordinary missing
(`.`) and all 27 special missing codes (`._` and `.A` through `.Z`). The reader
also accepts older files that stored the letter or underscore as a complemented
ASCII code. Numeric fields default to eight bytes. A declared length of three
through seven bytes keeps the most significant bytes, so a value can lose
precision when stored. Missing codes fit in three bytes.

**Metadata.** The writer embeds the dataset label, variable labels, and
format/informat names with width/digits; the reader reads them back. An encrypted
write replaces the `.sas7bdat` file and removes any existing `.csv` and
`.labels` files with the same member name. If removal fails, OpenSAS reports
which file remains. Encrypted reads ignore plaintext labels and never fall back
to a same-name `.csv` or `.xpt`.

The reader checks the structure of the decrypted data. These checks cannot
establish that the contents are authentic or unchanged.

## Further reading

- [Public documentation and format references](sas7bdat-aes-research.md)
- [Reader and writer architecture](sas7bdat-aes-architecture.md)
- [OpenSAS tests](sas7bdat-aes-testing.md)

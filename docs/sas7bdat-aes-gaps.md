# Encrypted dataset support and limits

OpenSAS reads and writes standalone, uncompressed 64-bit little-endian
`.sas7bdat` files with AES or AES2 encryption.

| Area | Scope |
| --- | --- |
| File layout | The writer emits 64-bit files. Encrypted 32-bit files are unverified. Compression and big-endian files are unsupported. |
| Key syntax | Quoted and unquoted literals work after macro expansion. The option parser does not evaluate general expressions. |
| Output | Use a DATA step with a directory libref. WORK, new procedure outputs, single-file librefs and XPORT targets do not support encryption. |
| In-place changes | A keyed PROC SORT preserves AES or AES2. Encrypted writes refuse a detected SAS7BNDX companion index. Encrypted MODIFY, APPEND, PROC DATASETS CHANGE and SQL row or schema updates are unsupported. |
| Cached reads | Supply the key on each input. Implicit procedure inputs, SET prefixes and OPEN() cannot reuse an earlier key. Dictionary views hide cached columns and counts. Directory listings still show file names. Use explicit PROC CONTENTS with a key for their metadata. |
| Other protection modes | `ENCRYPT=YES`, dataset passwords, stored keys and metadata-bound libraries are unsupported. |
| Numeric precision | Numeric lengths of 3–8 bytes are supported. Use 8 for full precision. Reading a shortened value cannot recover discarded precision. |
| Metadata | The file stores dataset and variable labels, formats and informats. Encrypted output omits the usual CSV and label files. |
| Data integrity | The reader checks the file structure. Those checks cannot guarantee that the contents are unchanged. |
| Failed writes | Encrypted output replaces the target atomically. If cleanup fails, OpenSAS reports the remaining plaintext file and exits with an error. |

See the [file format](sas7bdat-aes.md#file-layout) and
[regression coverage](sas7bdat-aes-testing.md#regression-coverage).

# Encrypted dataset support and limits

OpenSAS reads and writes standalone, uncompressed 64-bit little-endian
`.sas7bdat` files with AES or AES2 encryption.

| Area | Scope |
| --- | --- |
| File layout | The writer emits 64-bit files. Encrypted 32-bit files are unverified. Compression and big-endian files are unsupported. |
| Key syntax | Quoted and unquoted literals work after macro expansion. The option parser does not evaluate general expressions. |
| Output | Use a DATA step with a directory libref. Procedure output, single-file librefs and XPORT targets do not support encryption. |
| Other protection modes | `ENCRYPT=YES`, dataset passwords, stored keys and metadata-bound libraries are unsupported. |
| Numeric precision | Numeric lengths of 3–8 bytes are supported. Use 8 for full precision. Reading a shortened value cannot recover discarded precision. |
| Metadata | The file stores dataset and variable labels, formats and informats. Encrypted output omits the usual CSV and label files. |
| Data integrity | The reader checks the file structure. Those checks cannot guarantee that the contents are unchanged. |
| Failed writes | Key and option errors stop the write before it touches the target. A filesystem error during the write can still leave a partial file. |

See the [file format](sas7bdat-aes.md#file-layout) and
[regression coverage](sas7bdat-aes-testing.md#regression-coverage).

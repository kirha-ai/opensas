# Testing encrypted datasets in OpenSAS

Run the following commands from the repository root with Zig 0.16.0.

```sh
zig build install gate
zig run tests/corpus_runner.zig -- zig-out/bin/opensas tests/corpus/supplemental
```

The tests use invented records and public test keys. OpenSAS creates
encrypted files during the run and reads them back. A round trip checks
that the reader and writer agree on the data and metadata.

## Check both engines

The [file exchange runner](../scripts/check_sas7bdat_aes.py) uses Python 3
with the standard library and the installed OpenSAS executable. It uses an
invented dataset and a public test key. Run it from the repository root.
Use a fresh directory for each exchange. Generated SAS programs, logs and
archives are local test artifacts.

### Local checks

```sh
python3 scripts/check_sas7bdat_aes.py local
python3 scripts/check_sas7bdat_aes.py local --rows 10000 --extra 190
python3 scripts/check_sas7bdat_aes.py local --rows 1000000
```

The first command checks populated and empty AES and AES2 files. The
other commands exercise 200 columns and one million rows separately.
The runner checks row order and values, all 28 numeric missing values,
3–8 byte numeric widths, precision loss, UTF-8 and embedded blanks.
It checks column order, types, lengths, labels, formats, informats and
the observation count through PROC CONTENTS, including for empty files.

Each operation starts a new OpenSAS process. Reads with a missing or
incorrect key must fail. A rejected sort or invalid DATA option must preserve the
original bytes. On POSIX a child with a 4 KiB file limit forces a partial write
to test replacement and temporary file cleanup. A separate read tests
a truncated file. The runner also checks for unexpected sidecar files
and keys in diagnostics.

### Exchange with SAS 9.4

Use a UTF-8 SAS 9.4 session with a writable WORK library and home
directory. The test programs embed the encrypted bytes as hex so the
two engines can run on separate machines. The example uses SAS Studio.

1. Run `python3 scripts/check_sas7bdat_aes.py prepare .zig-cache/aes-run`.
   Run the generated `exchange.sas` in SAS. Save the full plain text log as
   `.zig-cache/aes-run/studio.log` and download the printed ZIP name from
   your SAS home directory into that folder as `response.zip`.
2. Run the command below. It verifies the SAS run ID, version, counts,
   comparisons and update results. It reads all eight ZIP members in
   isolated directories and writes `return.sas`.

   ```sh
   python3 scripts/check_sas7bdat_aes.py reply .zig-cache/aes-run \
     .zig-cache/aes-run/studio.log .zig-cache/aes-run/response.zip
   ```

3. Run `return.sas` in SAS and save the full plain text log as
   `.zig-cache/aes-run/return.log`. Check the result with the command below.

   ```sh
   python3 scripts/check_sas7bdat_aes.py finish .zig-cache/aes-run \
     .zig-cache/aes-run/return.log
   ```

SAS compares the OpenSAS files against freshly computed references,
then adds 7 to three amounts in each populated file. OpenSAS checks the
returned values and the SAS-created originals. A keyed DATA step adds 5
to those three amounts in each original. SAS then compares the rewritten
files against its own references.
Different increments catch a swapped or unchanged file. The two empty
cases use row counts and a separate comparison of the full column
descriptors. There are no values to compare in those cases.

The exchange covers standalone, uncompressed AES and AES2 datasets.
The larger local runs use OpenSAS alone. Keep the result of each run
separate from claims about other SAS releases and file layouts.

## Regression coverage

| Tests | What they check |
| --- | --- |
| [Dataset options](../src/io.zig) | Quoted and unquoted keys, key length, missing values and unsupported options |
| [File reader and writer](../src/sas7bdat.zig) | Plain, AES and AES2 round trips, empty datasets, numeric widths, exact missing codes, labels, formats, informats and errors |
| [Cryptographic primitives](../src/sas7bdat_crypto.zig) | Known-answer tests and credential length checks |
| [Command line](../src/main.zig) | Repeated reads, implicit inputs, metadata access, failed writes, sorting and plaintext cleanup |

## Checks for future changes

- Compare row counts, column order, types, declared lengths, missing values
  and labels. Check the schema even when the dataset is empty.
- Check ordinary `.`, `._` and each of `.A` through `.Z` by equality. A count from
  `missing(x)` alone cannot detect a changed code. The numeric tests also check
  known bytes independently of the round trip and read older missing tags.
- Check declared numeric lengths from 3 through 8 on empty and populated
  tables. Include a value that loses precision at short widths and a character
  field immediately after the numeric fields to detect offset errors.
- Check that each reference supplies the correct key, including when a
  previous step has already loaded the dataset.
- Confirm that key and option errors leave existing output files unchanged.
- Check that diagnostics omit keys and that encrypted writes leave no
  plaintext CSV or label files.
- Run the unencrypted dataset tests too. Both paths share the metadata
  reader and writer.

See the [implementation limits](sas7bdat-aes-gaps.md) for unsupported cases.

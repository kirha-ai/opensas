# Testing encrypted datasets in OpenSAS

Run the following commands from the repository root with Zig 0.16.0.

```sh
zig build install gate
zig run tests/corpus_runner.zig -- zig-out/bin/opensas tests/corpus/supplemental
```

The tests use invented records and public test keys. OpenSAS creates
encrypted files during the run and reads them back. A round trip checks
that the reader and writer agree on the data and metadata.

## Regression coverage

| Tests | What they check |
| --- | --- |
| [Dataset options](../src/io.zig) | Quoted and unquoted keys, key length, missing values and unsupported options |
| [File reader and writer](../src/sas7bdat.zig) | Plain, AES and AES2 round trips, empty datasets, numeric widths, exact missing codes, labels, formats, informats and errors |
| [Cryptographic primitives](../src/sas7bdat_crypto.zig) | Known-answer tests and credential length checks |
| [Command line](../src/main.zig) | Repeated reads with different credentials, errors, stale CSV files and encrypted output |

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

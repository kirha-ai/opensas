<div align="center">

# OpenSAS

**An open-source interpreter for the SAS® 9.4 language.**<br>
A standalone binary that runs SAS everywhere for you or your coding agents.


[![ci](https://github.com/kirha-ai/opensas/actions/workflows/ci.yml/badge.svg)](https://github.com/kirha-ai/opensas/actions/workflows/ci.yml)
[![release](https://img.shields.io/github/v/release/kirha-ai/opensas?sort=semver&color=2ea043)](https://github.com/kirha-ai/opensas/releases)
[![zig 0.16](https://img.shields.io/badge/zig-0.16.0-f7a41d?logo=zig&logoColor=white)](https://ziglang.org)
[![license](https://img.shields.io/badge/license-Apache--2.0-blue)](LICENSE)

[**Try it in the browser**](https://kirha.com/playground/opensas) · [**Download**](https://github.com/kirha-ai/opensas/releases) · [**The build story**](https://kirha.com/research/opensas)

<br>

<a href="https://kirha.com/playground/opensas"><img src="docs/web-demo.png" alt="OpenSAS running a DATA step and PROC MEANS in the playground" width="880"></a>

</div>

<br>

 The OpenSAS community, although currently focused on the mandatory subset of SAS used in clinical trials, is always keeping an eye on expanding its feature support to achieve full compatibility with other industry use cases.

It reads and writes `.sas7bdat` and `.xpt` files and runs the DATA
step, the macro language, PROC SQL and the reporting and data-management PROCs.
Built on production clinical-trial (CDISC) pipelines.

- **Audit compliant.** Zero-dependency static binary that runs ubiquitously across Linux, macOS, Windows, WebAssembly.
- **Checked against SAS® 9.4.** OpenSAS output datasets have been diffed against official runtime output. For what it supports, the bytes match.
- **Fails loud.** Unsupported language feature stops with a dedicated error code (2) and line number so you or your agent can differentiate from programming error (1). Zero false positives.

## Quick start

Grab a binary from the [releases page](https://github.com/kirha-ai/opensas/releases)
(Linux arm64 and x86_64, Windows x86_64, macOS arm64), or build it with Zig 0.16.0:

```sh
git clone https://github.com/kirha-ai/opensas && cd OpenSAS
zig build -Doptimize=ReleaseFast        # binary at zig-out/bin/opensas
```

Write a program:

```sas
data vitals;
  input usubjid $ visit $ sysbp diabp;
  map = round(diabp + (sysbp - diabp) / 3, 0.1);
  datalines;
S001 BASELINE 128 82
S001 WEEK4    121 79
S002 BASELINE 142 91
S002 WEEK4    135 88
;
run;

proc sort data=vitals; by usubjid descending visit; run;

proc print data=vitals noobs;
  where map > 100;
run;
```

Run it:

```
$ opensas vitals.sas
usubjid   visit      sysbp   diabp     map

S002      WEEK4        135      88   103.7
S002      BASELINE     142      91     108
```

`opensas --sasautos ./macros program.sas` adds an autocall macro library. A
`libname` points to a directory; members resolve as `.sas7bdat`, `.xpt` or
`.csv`, and datasets the program writes land there in the same formats.
For native UNIVARIATE distribution plots, `opensas --graphics-dir figures program.sas`
writes numbered SVG files and reports their paths in the log. HISTOGRAM, CDF
(CDFPLOT), PPPLOT, QQPLOT and PROBPLOT support this output. Histograms show
observed bins, requested fitted densities and kernel estimates. QQPLOT supports
an opposite percentile axis with PCTLAXIS and grid lines. HREF/VREF accepts
values and TO/BY ranges on distribution plot axes, including percentiles on
probability plots. INSET displays
sample summaries and fitted parameters. CLASS levels share axes in a single
figure for each BY group, variable and requested curve. ODS GRAPHICS OFF
suppresses new figures. With ODS GRAPHICS ON, LISTING GPATH supplies the
directory and defaults to the current directory. A CLI directory takes precedence.
Existing files are preserved. PROC CORR produces scatter plots, confidence or
prediction ellipses, partial residual plots and scatter matrices through the same
directory. PLOTS=NONE and the PLOTS(MAXPOINTS=) cutoff suppress CORR output.
PROC FREQ draws frequency, cumulative frequency, relative deviation, mosaic and
agreement plots from its ordered, weighted tables. PLOTS(ONLY)= limits the graphs
to the requested kinds.

[`tests/programs/dm`](tests/programs/dm) is a complete example: a raw
demographics dataset mapped to the SDTM DM domain, with the expected output.

### Exit codes

| Code | Meaning |
|:---:|---|
| `0` | Clean run |
| `1` | Error in your program or command line: syntax, missing dataset, bad data, unreadable program file, no program, unknown option |
| `2` | Feature not supported, or an OpenSAS bug. [Open an issue](https://github.com/kirha-ai/opensas/issues/new) with the program. |

A script or an agent can route on the code without parsing the log: 1 is your
program, 2 is our gap.

With `ODS GRAPHICS ON`, a default graph that SAS draws and OpenSAS does not yet
draw does not stop the run: the tables are still written, a warning names the
graph, and the exit code is 2.

## In the browser

The interpreter compiles to `wasm32-wasi` and runs in the page. Programs and
data never leave your machine. The hosted version is at
[kirha.com/playground/opensas](https://kirha.com/playground/opensas); to serve
it yourself:

```sh
make wasm                        # builds web/opensas.wasm
python3 -m http.server -d web    # open http://localhost:8000
```

## How it is verified

Three suites run in CI on every push and before every release.

- **Unit tests.** `zig build test` runs 3,399 tests across four Zig test suites.
- **Conformance corpus.** `zig build corpus` runs the 3,806 SAS programs directly under `tests/corpus/`, including 238 statistical cases verified against SAS 9.4 M9. [Corpus fixtures](tests/corpus)
- **End-to-end programs.** 12 whole programs in [`tests/programs/`](tests/programs), datasets in and datasets out. Every output column and value is diffed against the golden dataset.

The `.sas7bdat` and `.xpt` readers and writers are round-tripped against files
written by SAS® 9.4. Fixtures use invented data or published samples such as the
CDISC pilot study.

### Running statistical tests

Completed STAT behavior is covered by self-contained corpus fixtures and Zig
tests in the default gate, including numerical, typed-data, RNG and graph-data
checks.

Run these commands from the repository root. Build the CLI once with `zig build install`.
The corpus runner runs the programs directly in the directory you give it.
Two statistical suites are available on demand outside the default gate.

```sh
# Run all 1,126 supplemental programs.
zig run tests/corpus_runner.zig -- zig-out/bin/opensas tests/corpus/supplemental

# Replay the 3 differences still to be fixed against their SAS 9.4 M9 expectations.
zig run tests/corpus_runner.zig -- zig-out/bin/opensas tests/corpus/pending
```

To run one case, append its `.sas` filename to the command for its directory.
The runner checks the result against the matching `.txt` file.

```sh
# One default, supplemental, or pending case, respectively.
zig run tests/corpus_runner.zig -- zig-out/bin/opensas tests/corpus stat_univ_fit_pareto_mle_seeded.sas
zig run tests/corpus_runner.zig -- zig-out/bin/opensas tests/corpus/supplemental stat_stratified_near_closehi.sas
zig run tests/corpus_runner.zig -- zig-out/bin/opensas tests/corpus/pending stat_freq_rr_antidiagonal_score2.sas
```

The runner exits with status 1 when a case fails. This is expected when replaying pending cases that still differ from SAS.

## What's supported

**DATA step.** Assignment, conditionals and `select`, all forms of `do` loops,
`goto`/`link`, `where`, arrays (multi-dimensional, `_temporary_`), `retain`,
`lag` and `dif`, multiple `output` targets, `drop`/`keep`/`rename`,
`length`/`label`/`format`/`informat`/`attrib`, `CALL` routines, hash and hash
iterator objects, `abort`, formatted, column and list `input` through
`infile`/`datalines`, and `put` through `file`.

**BY-group processing.** `first.` and `last.` flags, `set` concatenation and
interleaving, `merge` with `in=`, `update` and `modify`, and the dataset
options (`keep=`, `drop=`, `rename=`, `where=`, `firstobs=`, `obs=`).

**Macro language.** Nested macros with keyword and positional parameters,
`%let`/`%global`/`%local`, `%if` and `%do`, `%eval` and `%sysevalf`, `%sysfunc`,
the quoting functions, `&&` indirection, `%include`, autocall libraries, and
`CALL SYMPUT`/`SYMPUTX` resolved at step boundaries.

**Functions and formats.** 471 built-in functions with missing-value semantics,
including Perl regular expressions (`PRX*`) ([full list](docs/sas-functions.md)).
Numeric, character and date/time formats and informats, user formats through
`PROC FORMAT`, and format catalogs (`.sas7bcat`) found through `FMTSEARCH=`.

**Base procedures.** PRINT, SORT, MEANS and SUMMARY, FREQ, UNIVARIATE, CORR,
RANK, STANDARD, TRANSPOSE, REPORT, TABULATE, SQL, DATASETS, COPY, APPEND,
COMPARE, CONTENTS, FORMAT, DELETE, PRINTTO, IMPORT (CSV, delimited, XLSX),
EXPORT (CSV) and SGSCATTER.

**SAS/STAT procedures.** About 100 more, among them:

- *Linear and mixed models:* ANOVA, GLM, MIXED, GLIMMIX, GENMOD, GEE, REG,
  GLMSELECT, NESTED, VARCOMP, PLM, ORTHOREG, RSREG, QUANTREG, ROBUSTREG,
  TRANSREG, LOESS, GAM, TPSPLINE.
- *Categorical and survival:* LOGISTIC, CATMOD, PROBIT, LIFETEST, LIFEREG,
  PHREG, ICLIFETEST, ICPHREG, RMSTREG, QUANTLIFE, NPAR1WAY, MULTTEST, TTEST.
- *Multivariate and clustering:* PRINCOMP, FACTOR, CANCORR, CANDISC, DISCRIM,
  STEPDISC, CLUSTER, FASTCLUS, VARCLUS, TREE, CORRESP, MDS, PLS, CALIS.
- *Design, power and missing data:* POWER, GLMPOWER, PLAN, SEQDESIGN, SEQTEST,
  MI, MIANALYZE, PSMATCH, CAUSALTRT, SURVEYSELECT and the SURVEY* family.
- *Also:* the HP* procedures, MCMC, NLIN, NLMIXED, FMM, KDE, BOXPLOT,
  VARIOGRAM, KRIGE2D, STDIZE, STDRATE, SCORE and more.

**ODS.** `ODS OUTPUT` data sets, `ODS SELECT`/`EXCLUDE` and `ODS TRACE` for the
procedures that route their output objects (others fail loud on a selection
they cannot honour), and SVG plots under `ODS GRAPHICS ON`, including PROC
SGSCATTER.

**Dataset I/O.** Read and write `.sas7bdat` and XPORT `.xpt`, plus CSV-backed
libraries.

The grammar is catalogued production by production in
[`docs/sas9.4.ebnf`](docs/sas9.4.ebnf), with an `(* opensas *)` mark on each
implemented one.

**Not there yet.** SAS/GRAPH and the ODS Graphics procedures other than
SGSCATTER (GPLOT, SGPLOT, SGPANEL, ...), PROC IML, FCMP and DS2, and LIBNAME engines other than BASE/V9/XPORT.
They exit with code `2`. ODS destinations other than the listing (HTML, PDF,
RTF, ...) are accepted and their output goes to the listing.

## Development

```sh
zig build                    # debug binary
zig build gate               # test + corpus + programs (shared compile graph)
zig build test               # unit tests only
zig build corpus             # conformance corpus
zig build programs           # end-to-end programs
make arm amd windows macos   # cross-compile release binaries into dist/
```

```
src/             lexer, parser, DATA step, macro processor, PROCs, dataset I/O
tests/corpus/    one-feature .sas programs with expected listings
tests/programs/  end-to-end programs with input and golden datasets
docs/            grammar and function trackers, design decisions
web/             browser demo
```

## Contributing

The most useful contribution is a program that runs in SAS® 9.4 but not here.
Open an issue with the smallest `.sas` that reproduces it, the expected output,
and what OpenSAS produces along with its exit code.

Pull requests are welcome. Every non-trivial change ships with a test: a `test`
block next to the code, or a fixture in `tests/corpus/` with its expected output.
House rules live in [`CLAUDE.md`](CLAUDE.md), settled design decisions in
[`docs/decisions.md`](docs/decisions.md).

## About

OpenSAS is a research project by [KIRHA](https://kirha.com). Coding agents wrote
the implementation from the public SAS® 9.4 documentation. Correctness is judged
against reference output through the suites above, not against the agents' own
assessment. How the team was organised, what worked and what did not is written
up at [kirha.com/research/opensas](https://kirha.com/research/opensas).

## License

[Apache 2.0](LICENSE).

SAS® is a registered trademark of SAS Institute Inc. This project is not
affiliated with, endorsed by, or sponsored by SAS Institute Inc.

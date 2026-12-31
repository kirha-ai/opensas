<div align="center">

# OpenSAS

**Open-source interpreter for the SAS® 9.4 language**<br>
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

The OpenSAS community, although currently focused on the subset of SAS functionality used to produce regulatory submissions for clinical trials, aims to progressively expand its SAS 9.4 compatibility to support a broader range of industry use cases.

OpenSAS is built on production clinical-trial CDISC pipelines with the following goals:

- **Audit compliant.** Zero-dependency static binary that runs ubiquitously across Linux, macOS, Windows, and your web browser.
- **Byte-for-byte equivalence with SAS® 9.4.** OpenSAS is continuously diffed against SAS 9.4 by the community.
- **Zero false positives.** Unsupported language feature stops with a dedicated error code (2) to differentiate from programming error (1).

## Quick start

Grab a binary from the [releases page](https://github.com/kirha-ai/opensas/releases)
(Linux arm64 and x86_64, Windows x86_64, macOS arm64), or build it with Zig 0.16.0:

```sh
git clone https://github.com/kirha-ai/opensas && cd opensas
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

### Macros and libraries

`opensas --sasautos ./macros program.sas` adds an
autocall macro library. A `libname` points to a directory: members are read
from `.sas7bdat`, `.xpt` or `.csv` files, and datasets the program writes are
saved there in the same formats.

[`tests/programs/dm`](tests/programs/dm) is a complete example: a raw
demographics dataset mapped to the SDTM DM domain, with the expected output.

### Network access

`PROC HTTP` downloads over `http` and `https`, as in SAS 9.4: `url=`,
`method=` GET or POST, `out=<fileref>`, `in='<string>'` for a POST body, the
`HEADERS` statement, and the `SYS_PROCHTTP_STATUS_CODE` /
`SYS_PROCHTTP_STATUS_PHRASE` macro variables. The response is written to
`out=` only once it has arrived whole, and each request leaves a NOTE in the
log (method, URL, status, bytes).

`opensas --no-network program.sas` turns network access off: `PROC HTTP` then
stops with an ERROR and the run ends with exit code 1. A SAS program cannot
turn it back on. **Use `--no-network` to run a program you do not trust**: with
the network on, a program may contact any host.

### Graphics

`opensas --graphics-dir figures program.sas` writes each plot as a numbered SVG
file and logs its path.

- **Where files go.** `--graphics-dir` wins. Otherwise, under `ODS GRAPHICS ON`,
  `ODS LISTING GPATH=` sets the directory, and the default is the current one.
  Existing files are never overwritten.
- **Turning plots off.** `ODS GRAPHICS OFF` stops new figures from
  UNIVARIATE, CORR and FREQ. SGSCATTER always draws, as in SAS.

| Procedure | Plots |
|---|---|
| UNIVARIATE | HISTOGRAM (bins, fitted densities, kernel estimates), CDFPLOT, PPPLOT, QQPLOT, PROBPLOT |
| CORR | Scatter plots, confidence and prediction ellipses, partial residual plots, scatter matrices |
| FREQ | Frequency, cumulative frequency, relative deviation, mosaic and agreement plots |
| SGSCATTER | One scatter plot per `PLOT y*x` request |

UNIVARIATE plots also support `HREF=`/`VREF=` reference lines (values or
`TO`/`BY` ranges, percentiles on probability plots), `INSET` boxes with sample
statistics and fitted parameters, and QQPLOT's `PCTLAXIS` percentile axis and
grid lines. `CLASS` levels share one figure with common axes for each BY group,
variable and curve. In CORR, `PLOTS=NONE` and `PLOTS(MAXPOINTS=)` suppress
output; in FREQ, `PLOTS(ONLY)=` keeps only the requested plots.

For example, this program produces the plot below:

```sas
title 'Fisher Iris: Petal Length vs. Petal Width';
proc sgscatter data=sashelp.iris;
  plot PetalLength*PetalWidth;
run;
```

<img src="docs/sgscatter.svg" alt="PROC SGSCATTER scatter plot of petal length against petal width, rendered by OpenSAS" width="720">

### Output

The listing (`PROC PRINT` and other results, and `PUT` under `file print;`) goes
to stdout. The SAS log (`PUT`, `PUTLOG`, `NOTE`, `WARNING`, `ERROR`) goes to
stderr, the same split as SAS with `-stdio`:

```sh
opensas program.sas > program.lst 2> program.log
```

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

## Don't Trust, Verify

Three test suites run in CI on every push and before every release.

- **Unit tests.** `zig build test` runs 3,481 tests across four Zig test suites.
- **Conformance corpus.** `zig build corpus` runs the 3,872 SAS programs directly under `tests/corpus/`, including 238 statistical cases verified against SAS 9.4 M9. [Corpus fixtures](tests/corpus)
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
EXPORT (CSV), HTTP (GET and POST) and SGSCATTER.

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

#!/usr/bin/env python3
"""Process-level AES checks and a two-round file exchange with SAS 9.4."""

import argparse
import os
from pathlib import Path
import re
import secrets
import struct
import subprocess
import tempfile
import zipfile

# These are deliberately public, synthetic test inputs.
KEY = "Demo Key42"
WRONG = "demo Key42"
ACCESS = f"(encryptkey='{KEY}')"
MISSING = [".", "._"] + ["." + chr(i) for i in range(65, 91)]
CASES = {"a": "aes", "b": "aes2", "ea": "aes", "eb": "aes2"}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def columns(extra):
    # Name, numeric/character, byte width, label, format and informat.
    yield "id", 1, 8, "Sequence", ""
    for width in range(3, 9):
        yield f"n{width}", 1, width, "", ""
    yield "tag", 2, 16, "Text", ""
    yield "amount", 1, 8, "Amount", "comma12.2"
    yield "day", 1, 8, "Day", "date9."
    for i in range(extra):
        yield f"x{i}", 1, 8, "", ""


def fixture(name, rows, extra, mode=None, delta=0, native=False):
    opts = f"encrypt={mode} encryptkey='{KEY}'" if mode else ""
    if native:
        opts += " bufsize=8192"
    tokens = [f"data {name}(label='Fixture' {opts});"]
    for col, kind, width, label, fmt in columns(extra):
        tokens.append(f"length {col} {'$' if kind == 2 else ''}{width};")
        if label:
            tokens.append(f"label {col}='{label}';")
        if fmt:
            tokens.append(f"format {col} {fmt}; informat {col} {fmt};")
    tokens.append(f"do id=1 to {rows};")
    tokens.append("  n3=3.14;")
    for i, missing in enumerate(MISSING, 1):
        tokens.append(f"  if id={i} then n3={missing};")
    tokens.append("  n4=n3; n5=n3; n6=n3; n7=n3; n8=n3;")
    tokens.append("  tag='café, A'; if mod(id,2)=0 then tag='  two  words';")
    tokens.append("  day=22000+id; amount=(id-31)/4;")
    if delta:
        tokens.append(f"  if id in (1,28,{rows}) then amount=amount+{delta};")
    for i in range(extra):
        tokens.append(f"  x{i}=id*2-{i};")
    tokens.append("  output;\nend;\nrun;\n")
    return "\n".join(tokens)


def update(name, rows, delta):
    return (f"proc sql; update {name}{ACCESS} set amount=amount+{delta} "
            f"where id in (1,28,{rows}); quit;")


def limit_write():
    # Run only in a single-threaded POSIX child. Simulate running out
    # of space during a write without filling a disk or racing a kill.
    import resource
    import signal
    signal.signal(signal.SIGXFSZ, signal.SIG_IGN)
    resource.setrlimit(resource.RLIMIT_FSIZE, (4096, 4096))


def run(binary, folder, code, rc=0, limit=False):
    program = folder / "probe.sas"
    program.write_text("libname t '.';\n" + code + "\n", encoding="utf-8")
    env = os.environ.copy()
    env.pop("SASAUTOS", None)
    result = subprocess.run([binary, program.name], cwd=folder, env=env,
                            capture_output=True, timeout=300,
                            preexec_fn=limit_write if limit else None)
    log = (result.stderr + result.stdout).decode("utf-8")
    require(KEY.lower() not in log.lower(), "fixture key appeared in output")
    require(result.returncode == rc, f"expected exit {rc}, got {result.returncode}: {log[:350]}")
    if not rc:
        require(not re.search(r"^(ERROR|WARNING)\b", log, re.M), log[:350])
    return log


def readback(binary, folder, rows, extra, delta):
    # Check actual rows independently of the header count. No formatted
    # comparison of numeric values (in particular .A, .Z and ._).
    checks = ["id ne _n_", "day ne id+22000",
              f"amount ne (id-31)/4+{delta}*(id in (1,28,{rows}))",
              "(mod(id,2)=1 and tag ne 'café, A')",
              "(mod(id,2)=0 and tag ne '  two  words')"]
    for i, missing in enumerate(MISSING, 1):
        checks.append(f"(id={i} and n3 ne {missing})")
    checks.append("(id>28 and n3 ne 3.1396484375)")
    for width in range(4, 9):
        checks.append(f"(id<=28 and n{width} ne n3)")
        stored = struct.pack(">d", 3.14)[:width].ljust(8, b"\0")
        value = struct.unpack(">d", stored)[0]
        checks.append(f"(id>28 and n{width} ne {value!r})")
    for i in range(extra):
        checks.append(f"x{i} ne id*2-{i}")
    tests = "\n".join(f"if {expr} then do; put 'BAD {i} ' id=; stop; end;"
                      for i, expr in enumerate(checks))
    log = run(binary, folder, f"""
proc contents data=t.m{ACCESS} out=meta noprint; run;
data _null_; set meta;
put 'COL|' varnum '|' name '|' type '|' length '|' label '|' format '|'
    formatl '|' formatd '|' informat '|' informl '|' informd '|' memlabel '|' nobs '|';
run;
data _null_; set t.m{ACCESS} end=done;
{tests}
if done then put 'END ' _n_;
run;
%put READ_COMPLETE;
""")
    require("BAD " not in log and "READ_COMPLETE" in log.splitlines(), log[-250:])
    counts = re.findall(r"^END\s+(\d+)\s*$", log, re.M)
    require(counts == ([str(rows)] if rows else []), f"observations: {counts}, expected {rows}")
    schema = [[v.strip() for v in line.split("|")[1:-1]]
              for line in log.splitlines() if line.startswith("COL|")]
    expected = []
    for i, (col, kind, width, label, fmt) in enumerate(columns(extra), 1):
        parts = {"": ["", "0", "0"], "comma12.2": ["COMMA", "12", "2"],
                 "date9.": ["DATE", "9", "0"]}[fmt]
        expected.append([str(i), col, str(kind), str(width), label,
                         *parts, *parts, "Fixture", str(rows)])
    require(len(schema) == len(expected), f"expected {len(expected)} columns, got {len(schema)}")
    for actual, want in zip(sorted(schema, key=lambda c: int(c[0])), expected):
        require(actual == want, f"column mismatch: {actual} vs {want}")


def protected(folder, mode):
    names = {p.name for p in folder.iterdir()}
    require(names == {"probe.sas", "m.sas7bdat"}, f"unexpected files: {names}")
    image = (folder / "m.sas7bdat").read_bytes()
    require(image[320:328].rstrip(b" \0") == mode.upper().encode(), "wrong output mode")
    return image


def exercise(binary, root, case, rows, extra=0, image=None, delta=0):
    mode = CASES[case]
    if case.startswith("e"):
        rows = 0
    with tempfile.TemporaryDirectory(dir=root) as tmp:
        folder = Path(tmp)
        path = folder / "m.sas7bdat"
        if image is None:
            run(binary, folder, fixture("t.m", rows, extra, mode))
        else:
            path.write_bytes(image)
        original = path.read_bytes()
        readback(binary, folder, rows, extra, delta)
        require(protected(folder, mode) == original, "read changed the file")
        for opt in ("", f"(encryptkey='{WRONG}')"):
            log = run(binary, folder, f"data _null_; set t.m{opt}; put 'LEAK'; run;", 1)
            require("Invalid ENCRYPTKEY" in log and "LEAK" not in log, log[:160])
        log = run(binary, folder, f"proc sort data=t.m{ACCESS}; by id absent; run;", 1)
        require("BY variable absent" in log, log[:180])
        require(protected(folder, mode) == original, "failed operation changed the file")
        log = run(binary, folder,
                  f"data t.m(encrypt={mode} encryptkey='{KEY}' notreal=yes); id=0; run;", 1)
        require("Unrecognized dataset option" in log, log[:180])
        require(protected(folder, mode) == original, "invalid option replaced the file")
        if image is None and rows and os.name == "posix":
            log = run(binary, folder, fixture("t.m", 29, 0, mode), 2, limit=True)
            require("Could not write encrypted member" in log, log[:180])
            require(protected(folder, mode) == original, "partial write replaced the file")
        if not delta and rows:
            # Rewrite through a keyed DATA step. The original rows and
            # descriptors come from the file under test, including SAS files.
            run(binary, folder, f"""data t.m(label='Fixture' encrypt={mode} encryptkey='{KEY}');
set t.m{ACCESS};
if id in (1,28,{rows}) then amount=amount+5;
run;""")
            readback(binary, folder, rows, extra, 5)
        updated = protected(folder, mode)
        path.write_bytes(original[:-1])
        log = run(binary, folder, f"data _null_; set t.m{ACCESS}; put 'LEAK'; run;", 1)
        require("LEAK" not in log and "damaged" in log.lower(), log[:180])
        print(f"{case}: {mode}, {rows} rows, {10+extra} columns OK", flush=True)
        return original if image is None else updated


# The exchange uses only generated fixtures. Embed bytes in the program so
# SAS Studio needs no shared filesystem, external commands or upload plugin.
ROWS = 341


def embed(name, image):
    yield f'data _null_; file "%sysfunc(pathname(work))/{name}.sas7bdat" recfm=n;'
    for i in range(0, len(image), 96):
        yield f"put '{image[i:i+96].hex()}'x;"
    yield "run;"


def pack(token, name):
    return f"""
filename src "%sysfunc(pathname(work))/{name}.sas7bdat" recfm=n;
filename dest zip "~/{token}.zip" member="{name}.sas7bdat" recfm=n;
data _null_;
  rc=fcopy('src','dest');
  if rc then do; msg=sysmsg(); put 'ERROR: Copy failed ' msg; end;
run;
filename src clear;
filename dest clear;
"""


def exchange(root, token, images, returning):
    stage = "return" if returning else "exchange"
    lines = [
        "%let oldsrc=%sysfunc(getoption(source));",
        "%let oldnotes=%sysfunc(getoption(notes));",
        "options nosource nonotes;",
        f"%put AES_SUITE_BEGIN {token} {stage} &sysvlong4;",
    ]
    for case, image in images.items():
        rows = 0 if case.startswith("e") else ROWS
        name = f"{token}_{stage}_{case}"
        ref = f"{token}_ref_{case}"
        lines.extend(embed(name, image))
        lines.append(fixture(ref, rows, 0, delta=5 if returning else 0))
        # Empty PROC COMPARE emits a warning and has no values to test.
        # The independent observation count and descriptor checks still run.
        values = f"""proc compare base={ref} compare={name}{ACCESS} method=exact noprint; run;
%let value_rc=&syserr;
%let value_diff=&sysinfo;""" if rows else "%let value_rc=0; %let value_diff=0;"
        lines.append(f"""
%let actual=missing;
proc sql noprint;
  select count(*) into :actual trimmed from {name}{ACCESS};
quit;
%let count_rc=&sqlrc;
{values}
proc contents data={ref} out=_aes_ref noprint; run;
proc contents data={name}{ACCESS} out=_aes_got noprint; run;
proc sort data=_aes_ref; by varnum; run;
proc sort data=_aes_got; by varnum; run;
proc compare base=_aes_ref compare=_aes_got method=exact noprint;
  var varnum name type length label format formatl formatd informat informl informd memlabel nobs;
run;
%put AES_SUITE_CHECK {token} {case} &actual &count_rc &value_rc &value_diff &syserr &sysinfo;""")
        if not returning:
            native = f"{token}_native_{case}"
            lines.append(fixture(native, rows, 0, CASES[case], native=True))
            lines.append(pack(token, native))
            if rows:
                lines.append(update(name, rows, 7))
                lines.append(f"%put AES_SUITE_UPDATE {token} {case} &sqlrc &sqlobs;")
            lines.append(pack(token, name))
    lines.extend([f"%put AES_SUITE_END {token} {stage};",
                  "options &oldsrc &oldnotes;"])
    program = root / f"{stage}.sas"
    with program.open("x", encoding="utf-8") as output:
        output.write("\n".join(lines) + "\n")
    print(f"Run {program} in SAS 9.4 and keep its log.")


def check_log(text, token, stage):
    require(KEY.lower() not in text.lower(), "fixture key appeared in SAS log")
    require(not re.search(r"^\s*(ERROR|WARNING)\b", text, re.M), "SAS diagnostics in log")
    markers = [" ".join(line.split()) for line in text.splitlines()
               if line.strip().startswith("AES_SUITE_")]
    require(markers and markers[0].startswith(f"AES_SUITE_BEGIN {token} {stage} 9.04."),
            "missing SAS 9.4 release or wrong run")
    expected = []
    for case in CASES:
        rows = 0 if case.startswith("e") else ROWS
        expected.append(f"AES_SUITE_CHECK {token} {case} {rows} 0 0 0 0 0")
        if stage == "exchange" and rows:
            expected.append(f"AES_SUITE_UPDATE {token} {case} 0 3")
    expected.append(f"AES_SUITE_END {token} {stage}")
    require(markers[1:] == expected, f"failed or incomplete SAS checks: {markers}")
    print(markers[0], "OK")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--binary", type=Path, default=Path("zig-out/bin/opensas"))
    sub = parser.add_subparsers(dest="action", required=True)
    local = sub.add_parser("local", help="OpenSAS only, no SAS installation needed")
    local.add_argument("--rows", type=int, default=ROWS)
    local.add_argument("--extra", type=int, default=0, help="extra numeric columns")
    for name in ("prepare", "reply", "finish"):
        cmd = sub.add_parser(name)
        cmd.add_argument("folder", type=Path)
        if name != "prepare":
            cmd.add_argument("log", type=Path, help="plain text SAS log")
        if name == "reply":
            cmd.add_argument("archive", type=Path, help="ZIP produced by exchange.sas")
    args = parser.parse_args()
    binary = args.binary.resolve()
    if args.action == "local":
        require(args.rows >= 29 and args.extra >= 0, "need >=29 rows and >=0 extra columns")
        for case in CASES:
            exercise(binary, Path.cwd(), case, args.rows, args.extra)
        if os.name != "posix":
            print("SKIP partial-write injection (requires POSIX)")
        return
    root = args.folder.resolve()
    if args.action == "prepare":
        root.mkdir(parents=True)
        token = "os" + secrets.token_hex(5)
        (root / "run.txt").write_text(token, encoding="ascii")
        images = {case: exercise(binary, root, case, ROWS) for case in CASES}
        exchange(root, token, images, False)
        print(f"Download {token}.zip from your SAS home directory.")
        return
    token = (root / "run.txt").read_text(encoding="ascii")
    require(re.fullmatch(r"os[0-9a-f]{10}", token), "invalid run ID")
    text = args.log.read_text(encoding="utf-8")
    if args.action == "finish":
        check_log((root / "exchange.markers").read_text(encoding="utf-8"), token, "exchange")
        check_log(text, token, "return")
        print("All four SAS 9.4 file exchange directions passed.")
        return
    check_log(text, token, "exchange")
    images = {}
    with zipfile.ZipFile(args.archive) as archive:
        expected = [f"{token}_{stage}_{case}.sas7bdat"
                    for stage in ("native", "exchange") for case in CASES]
        require(sorted(archive.namelist()) == sorted(expected), "wrong files in SAS ZIP")
        for case in CASES:
            for stage in ("native", "exchange"):
                name = f"{token}_{stage}_{case}.sas7bdat"
                require(archive.getinfo(name).file_size <= 4 * 1024**2, "oversized fixture")
                print(stage, end=" ")
                image = exercise(binary, root, case, ROWS, image=archive.read(name),
                                 delta=7 if stage == "exchange" else 0)
                if stage == "native":
                    images[case] = image
    exchange(root, token, images, True)
    # Keep only the run-specific verdict, not unrelated SAS session details.
    markers = [s.strip() for s in text.splitlines() if s.strip().startswith("AES_SUITE_")]
    (root / "exchange.markers").write_text("\n".join(markers) + "\n", encoding="utf-8")


if __name__ == "__main__":
    try:
        main()
    except (ValueError, OSError, subprocess.TimeoutExpired, zipfile.BadZipFile) as error:
        raise SystemExit(f"FAIL: {error}")

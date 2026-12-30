/* GAP-sqlglobalstmt: OPTIONS, FILENAME and LIBNAME are global statements and
   SAS 9.4 runs them where they stand inside a PROC SQL step. opensas stopped
   the step with "PROC SQL: unsupported statement" (rc 2).
   Expected values from a SAS 9.4 run of this program with the scratch paths
   under the WORK directory (T1/T2 print the path given, T6 read a member the
   run had written itself). Invented data (D-011). */
data a; x=1; output; x=.; output; x=3; output; run;

/* T1: FILENAME after an INTO in the same step reads the new value
   (opensas resolved &d to the value from before the step: none). */
%let d=none;
proc sql noprint;
  select distinct 'sqlglobal_dir' into :d trimmed from a;
  filename ff ".zig-cache/&d..txt";
  %put T1 inside: %sysfunc(pathname(ff));
quit;
%put T1 after: %sysfunc(pathname(ff));

/* T2: FILENAME with no INTO before it. */
proc sql;
  filename f2 ".zig-cache/sqlglobal_plain.txt";
  %put T2 inside: %sysfunc(pathname(f2));
quit;
%put T2 after: %sysfunc(pathname(f2));

/* T3: OPTIONS takes effect for the statements after it, not before. */
proc sql;
  select x from a;
  options missing='M';
  select x from a;
  options missing='.';
  select x from a where x=.;
quit;

/* T4: OPTIONS with a value from an INTO in the same step. */
%let mc=Q;
proc sql;
  select distinct 'Z' into :mc trimmed from a;
  options missing="&mc";
  select x from a where x ne 1;
  options missing='.';
quit;

/* T5: LIBNAME serves the statements after it; CLEAR deassigns. */
proc sql;
  libname t ".zig-cache";
  %put T5 assigned: libref=%sysfunc(libref(t));
  create table t.sqlglobal_m as select x*10 as y from a;
  select * from t.sqlglobal_m;
  libname t clear;
  %put T5 cleared: libref=%sysfunc(libref(t));
quit;

/* T6: a libref bound inside the step, its path from an INTO, reads a member
   from disk (the step's own input load ran before the libref existed). */
%let p=sqlglobal_nowhere;
proc sql;
  select distinct 'tests/corpus/includes/dslabel' into :p trimmed from a;
  libname r "&p";
  select * from r.d;
  libname r clear;
quit;
%put T6 after: libref=%sysfunc(libref(r)) syserr=&syserr;

/* T7: TITLE and the global statements mix in one step. */
proc sql;
  title 'after options';
  options nodate;
  select x from a where x=3;
  filename f7 ".zig-cache/sqlglobal_seven.txt";
  %put T7 path=%sysfunc(pathname(f7));
quit;
title;

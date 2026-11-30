/* STAT-CONTENTS-001: ODS SELECT POSITION routes the PROC CONTENTS listing to
 * the "Variables in Creation Order" (Position) table. Expected output is a
 * SAS 9.4M9 run of this program (2026-11-29), not opensas output. Covers the
 * selection lifetime (before or inside the step, ended by RUN or QUIT,
 * repeated, path form, LISTING-specific), VARNUM / ORDER=VARNUM, the forms
 * that create no Position table (no VARNUM, SHORT, NOPRINT), DATA=_ALL_
 * pages with repeated titles, and the layout (long names, length 1200,
 * formats, informats, labels, 3-digit positions, LINESIZE=64 narrowing the
 * gutters to 3 blanks). The SAS listing's leading page-start blank line is
 * dropped, as in the other stat_* fixtures. Invented data and SASHELP.CLASS. */
options nodate nonumber nocenter linesize=160 pagesize=max;
title; footnote;
data work.d1;
  length abcdefghijklmnopqrstuvwxyz_12345 8 c $1200;
  format x 8.2 dt date9.;
  informat dt date9.;
  label x='Measured value with a fairly long label text' c='Code';
  abcdefghijklmnopqrstuvwxyz_12345=1; c='abc'; x=1.5; dt=0; y=2;
run;
data work.d2; a=1; b='x'; run;
data work.d3; informat q $char5.; q='a'; z=1; run;
title 'P01 varnum, selection inside the step';
proc contents varnum data=work.d1;
ods select position;
run;
title 'P02 no varnum: no Position table';
proc contents data=work.d1;
ods select position;
run;
title 'P03 varnum short: no Position table';
proc contents varnum short data=work.d1;
ods select position;
run;
title 'P04 order=varnum';
title2 'second title line';
proc contents order=varnum data=work.d3;
ods select position;
run;
title 'P05 selection before the step';
ods select position;
proc contents varnum data=work.d2;
run;
title 'P06 noprint';
ods select position;
proc contents varnum data=work.d2 noprint;
run;
title 'P07 repeated selection, data=_all_';
ods select position;
ods select position;
proc contents varnum data=work._all_;
run;
title 'P08 ended by quit, path form';
ods select Contents.DataSet.Position;
proc contents varnum data=work.d2;
quit;
title 'P09 listing-specific selection';
ods listing select position;
proc contents varnum data=work.d3;
run;
title 'P10 a step that creates no Position table lists nothing';
ods select position;
proc print data=work.d2 noobs; var b; run;
title 'P11 select none';
ods select none;
proc contents varnum data=work.d2; run;
ods select all;
title 'P12 the documented SASHELP step';
proc contents varnum data=sashelp.class;
ods select position;
run;
data work.wide; array v{105} v1-v105; do i=1 to 105; v{i}=i; end; run;
title 'P13 106 variables';
proc contents varnum data=work.wide;
ods select position;
run;
options linesize=64;
title 'P14 linesize 64';
data work.d4; length averyveryverylongvariablename_x 8; label averyveryverylongvariablename_x='Short label'; averyveryverylongvariablename_x=1; run;
proc contents varnum data=work.d4;
ods select position;
run;

/* STAT-CONTENTS-001: ODS SELECT POSITION under OPTIONS CENTER (the SAS
 * default). Expected output is a SAS 9.4M9 run of this program (2026-11-29),
 * not opensas output; the listing's leading page-start blank line is dropped.
 * SAS centres each title, the procedure title and the table on LINESIZE with
 * the left margin floor((LINESIZE - width) / 2); the table title is centred
 * over the table as under NOCENTER; a missing TITLEn below a later title
 * prints as a blank centred line; leading blanks of a title are kept.
 * Covers even/odd LINESIZE and widths, a table exactly LINESIZE wide, the
 * gutter narrowing to 3 at LINESIZE=64, labels/formats/long names,
 * DATA=_ALL_ pages (member-name order) with repeated titles, and the POSITION option
 * (with or without VARNUM: the same table). Invented data. */
options nodate nonumber center pagesize=max;
title; footnote;
data work.d1;
  length abcdefghijklmnopqrstuvwxyz_12345 8 c $1200;
  format x 8.2 dt date9.;
  informat dt date9.;
  label x='Measured value with a fairly long label text' c='Code';
  abcdefghijklmnopqrstuvwxyz_12345=1; c='abc'; x=1.5; dt=0; y=2;
run;
data work.d2; a=1; b='x'; run;
data work.d5; abcdefghi=1; b='x'; run;
options linesize=160;
title 'C01 ls160 wide';
proc contents varnum data=work.d1; ods select position; run;
options linesize=100;
title 'C02 ls100 d2 even';
title2 'odd title2';
proc contents varnum data=work.d2; ods select position; run;
options linesize=99;
title 'C03 ls99 d2 odd';
title2 'even title2x';
proc contents varnum data=work.d2; ods select position; run;
options linesize=100;
title 'C04 ls100 d5 odd w';
proc contents varnum data=work.d5; ods select position; run;
options linesize=99;
title 'C05 ls99 d5 oddw';
proc contents varnum data=work.d5; ods select position; run;
options linesize=64;
title 'C06 ls64';
data work.d4; length averyveryverylongvariablename_x 8; label averyveryverylongvariablename_x='Short label'; averyveryverylongvariablename_x=1; run;
proc contents varnum data=work.d4; ods select position; run;
options linesize=160;
title 'C07 all';
proc contents varnum data=work._all_; ods select position; run;
options linesize=64;
data work.e1; label v='abcdefghijklmnopqrstuvwxyz123456'; v=1; run;
data work.e2; label v='abcdefghijklmnopqrstuvwxyz1234567'; v=1; run;
title 'E1 w64 ls64';
proc contents varnum data=work.e1; ods select position; run;
title 'E2 w65 ls64';
proc contents varnum data=work.e2; ods select position; run;
title 'E3 title2 missing';
title3 'third after gap';
proc contents varnum data=work.e1; ods select position; run;
title '   lead blanks title';
proc contents varnum data=work.e1; ods select position; run;
options linesize=100;
title 'P1 position option';
proc contents position data=work.d2; ods select position; run;
title 'P2 position varnum';
proc contents position varnum data=work.d2; ods select position; run;

/* STAT-CONTENTS-001 loud gaps under OPTIONS CENTER: SAS 9.4M9 folds a table
 * wider than LINESIZE even with 2-blank gutters (Variable and Label cells
 * wrap; output/c001 probe C09 of the dev3 run, 2026-11-29); that folding is
 * not built, so the step fails loud instead of printing an unfolded listing.
 * expect-rc: 2 */
options center linesize=100 pagesize=max;
data work.d1;
  length abcdefghijklmnopqrstuvwxyz_12345 8 c $1200;
  format x 8.2 dt date9.;
  informat dt date9.;
  label x='Measured value with a fairly long label text' c='Code';
  abcdefghijklmnopqrstuvwxyz_12345=1; c='abc'; x=1.5; dt=0; y=2;
run;
data work.d2; a=1; b='x'; run;
title 'G1 folded table';
proc contents varnum data=work.d1; ods select position; run;

/* expect-rc: 2
   STAT-SCORE-003 boundary: PROC SCORE ignores OUTEST= rows whose _TYPE_ is
   not PARMS (verified with SAS 9.4 on a hand-built SEB row, see
   stat_score003_sasverified.sas), but the producer options OUTSEB and
   TABLEOUT of PROC REG are not implemented (owned by the PROC REG statement
   ticket), so the producer step must fail visibly (D-009 gap). */
options nocenter;
title;
data h; input x y; datalines;
1 2
2 4
3 5
;
proc reg data=h outest=e outseb noprint; model y=x; run;

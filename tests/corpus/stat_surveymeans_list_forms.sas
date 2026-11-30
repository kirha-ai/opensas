/* STAT-SURVEYMEANS-001: STRATA / LIST forms (physical p.9933): with
 * CLUSTER (Clus column), several and character STRATA variables, a
 * formatted STRATA variable (values left-aligned, internal order), STRATA /
 * NOCOLLAPSE (accepted by SAS), ALPHA=0.123 (heading 87.7%). Invented data.
 * Expected listing: SAS 9.4 output of this exact program (2026-11-29; blank
 * lines at step boundaries dropped).
 */
options nodate nonumber nocenter linesize=160;
data r;
input y w g $ k r1 r2 r3 r4 s c;
datalines;
11 2 a 1 2 2 0 3 1 1
13 1 b 2 1 0 2 1 1 1
12 1 a 1 0 1 2 1 1 2
16 3 b 2 3 4 3 2 2 3
10 2 a 1 2 3 2 2 2 3
14 1 b 1 1 1 1 0 2 4
15 2 a 2 3 2 2 2 2 5
;
title 'L1 list cluster';
proc surveymeans data=r; var y; strata s / list; cluster c; run;
title 'L2 list character two strata';
proc surveymeans data=r; var y; strata g s / list; run;
title 'L3 nocollapse';
proc surveymeans data=r; var y; strata s / nocollapse; run;
title 'A1 alpha 0.123';
proc surveymeans data=r alpha=0.123; var y; run;
proc format; value grp 1-2='low' 3-high='high'; run;
data fm; input k j g $ y; datalines;
1 1 a 3
2 2 b 4
3 3 a 5
2 4 b 6
1 3 a 2
;
title 'F3 formatted strata list';
proc surveymeans data=fm; var y; strata j / list; format j grp.; run;

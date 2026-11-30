/* STAT-SURVEYMEANS-001: NOMCAR (physical p.9935): observations with a
 * missing analysis value stay in the variance design as a domain (zero
 * weight), with the whole sample's strata, clusters, df and sampling rates;
 * the Variance Estimation table (Taylor Series / NOMCAR) is shown even
 * without missing values and follows Stratum Information; no Missing column
 * for categorical variables. Invented data. Expected listing: SAS 9.4
 * output of this exact program (2026-11-29; blank lines at step boundaries
 * dropped).
 */
options nodate nonumber nocenter linesize=160;
data a;
input y z g $ w s c;
datalines;
11 4 a 2 1 1
13 . b 1 1 1
12 5 a 1 1 2
16 7 . 3 2 3
. 2 b 2 2 3
14 3 a 1 2 4
15 . b 2 2 5
;
title 'N1 nomcar weight strata cluster';
proc surveymeans data=a nomcar; var y z; weight w; strata s; cluster c; run;
title 'N2 nomcar no missing';
proc surveymeans data=a nomcar; var w; run;
title 'N3 nomcar total';
proc surveymeans data=a nomcar total=20; var y z; strata s / list; run;
title 'N4 nomcar categorical';
proc surveymeans data=a nomcar; var g y; run;

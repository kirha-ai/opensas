/* STAT-CALIS-006: PATH parameter names wider than the default 9-column
 * Parameter field (9, 12 and 31 characters; mixed case kept as typed) widen
 * the PATH List and Optimization Start tables, also under a MODEL label;
 * a `root__` prefix-name generating 9-character names. Expected listing =
 * SAS 9.4 / SAS/STAT 15.4 run of this program (2026-11-29), except the
 * Optimization Start gradients and Max Abs Gradient Element (SAS prints
 * ~1e-15 residue; the exact saturated-model value is 0, user decision
 * 2026-11-29). Invented data.
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
data sample;
 input x z y group $ weight freq;
 datalines;
1 1 4 A 1 1
2 1 6 A 2 1
3 2 7 A 1 2
4 1 9 A 1 1
5 3 13 A 2 1
6 2 12 A 1 1
7 4 17 B 1 1
8 3 19 B 2 2
9 5 20 B 1 1
10 3 23 B 1 1
11 5 25 B 2 1
12 4 24 B 1 1
;
run;
title "Case 31";
proc calis data=sample; path y <=== x z = longparmn B2; run;
title "Case 32";
proc calis data=sample; path y <=== x z = averyveryverylongparametername1 b2; run;
title "Case 33";
proc calis data=sample; model 1 / label='Lab'; path y <=== x z = coefficientx Coefz; run;
title "Case 34";
proc calis data=sample; path y <=== x z = longroot__ longroot__; run;

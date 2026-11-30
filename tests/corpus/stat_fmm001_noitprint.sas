/* expect-rc: 0
 * STAT-FMM-001: PROC FMM maximum likelihood for the homogeneous binomial
 * model without effects, listed with NOITPRINT (the default Iteration
 * History of SAS's dual quasi-Newton optimizer is not reproduced; see
 * stat_fmm001_gaps). Steps: the yeast counts of the published FMM Getting
 * Started example with SEED= and K=2 (the ticket's documented_feature case
 * without its iteration history), K=1 without SEED=, the same K=2 model in
 * two BY groups (statement_by shape), and two invented data sets (H with
 * FREQ, G with varying trials and missing rows). The last step is NOPRINT.
 * Expected listing: batched SAS 9.4 run of this program (2026-11-29);
 * Number of Threads is opensas's truthful 1 (SAS: 2).
 */
title;
data yeast;
input count f;
n = 5;
datalines;
0 213
1 128
2 37
3 18
4 3
5 1
;
run;
proc fmm data=yeast seed=314159 noitprint;
model count/n = / k=2;
freq f;
run;
proc fmm data=yeast noitprint;
model count/n = / k=1;
freq f;
run;
data twice;
set yeast;
do grp = 1 to 2;
output;
end;
run;
proc sort data=twice;
by grp;
run;
proc fmm data=twice noitprint;
by grp;
model count/n = / k=2;
freq f;
run;
data h;
input y n f @@;
datalines;
0 6 30 1 6 40 2 6 25 3 6 10 4 6 12 5 6 15 6 6 9
;
run;
proc fmm data=h noitprint;
model y/n = / k=2;
freq f;
run;
data g;
input y n @@;
datalines;
0 4 1 6 3 7 2 2 5 9 . 3 2 1
;
run;
proc fmm data=g noitprint;
model y/n = / k=2;
run;
proc fmm data=g noprint;
model y/n = / k=2;
run;

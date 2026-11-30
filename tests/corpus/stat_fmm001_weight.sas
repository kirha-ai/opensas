/* expect-rc: 0
 * STAT-FMM-001: WEIGHT in the binomial mixture estimation and the input
 * rules settled on SAS 9.4 (batched probes, 2026-11-29). A weight multiplies
 * each component log likelihood inside the mixture (p.3008) and the Pearson
 * term; starting values and Number of Events/Trials stay unweighted; AIC
 * counts use the frequencies. Steps: K=2 with WEIGHT; WEIGHT with an integer
 * FREQ; WEIGHT with a non-integer FREQ (truncated, same fit); non-integer
 * events and trials (used as they are); SEED= and K= given twice (the last
 * wins); DATA= given twice (the first wins, WARNING); several ID statements.
 * Expected listing: SAS 9.4 run of this program; Number of Threads is
 * opensas's truthful 1 (SAS: 2). Invented data.
 */
title;
data g;
input y n w f @@;
f2 = f + 0.6;
datalines;
0 4 1 1  1 6 2 2  3 7 0.5 1  2 2 1.5 3  5 9 1 1  1 3 3 1  2 5 0.7 2  4 8 2.5 1  0 5 1 2  6 7 1.2 1
;
run;
proc fmm data=g noitprint;
model y/n = / k=2;
weight w;
run;
proc fmm data=g noitprint;
model y/n = / k=2;
weight w;
freq f;
run;
proc fmm data=g noitprint;
model y/n = / k=2;
weight w;
freq f2;
run;
data ni;
set g;
output;
if _n_ = 1 then do;
y = 2.5; n = 5; output;
y = 2; n = 5.5; output;
end;
run;
proc fmm data=ni noitprint;
model y/n = / k=1;
run;
proc fmm data=g noitprint seed=1 seed=2;
model y/n = / k=2;
run;
proc fmm data=g noitprint;
model y/n = / k=1 k=2;
run;
proc fmm data=g data=ni noitprint;
model y/n = / k=1;
run;
proc fmm data=g noitprint;
model y/n = / k=1;
id w;
id f;
id w;
run;

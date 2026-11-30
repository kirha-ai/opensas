/* expect-rc: 1
 * STAT-ACECLUS-001: FREQ and WEIGHT statements and the SHORT option, checked against a
 * batched SAS 9.4 run (2026-11-28) on SASHELP.IRIS (public data).
 * FREQ: 1.5/2.5 truncate to 1/2, observation 5 has FREQ 0.5 (< 1, not used):
 * Observations = sum of frequencies = 199, the threshold uses n = 199, and
 * pairs within an observation's replicates count at distance 0. This run
 * also exercises the iteration-limit path ("WARNING: Iteration limit
 * exceeded."). WEIGHT: weights 1..2.5, observation 7 weight 0 and 8 weight
 * -1 are not used (Observations 148); OUTSTAT= gains a SUMWGT row (21 rows).
 * SHORT on unlabeled variables: only the option block,
 * initial estimate, threshold, iteration history and eigenvalue table.
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
title 'Q1 freq';
data irf; set sashelp.iris; f = 1 + (mod(_n_,3)=0) + 0.5; if _n_=5 then f=0.5; run;
proc aceclus data=irf p=.02 outstat=s1; var SepalLength SepalWidth PetalLength PetalWidth; freq f; run;
title 'Q2 weight';
data irw; set sashelp.iris; w = 1 + mod(_n_,4)/2; if _n_=7 then w=0; if _n_=8 then w=-1; run;
proc aceclus data=irw p=.02 outstat=s2; var SepalLength SepalWidth PetalLength PetalWidth; weight w; run;
title 'Q3 nolabel';
data nl; set sashelp.iris; attrib _all_ label=' '; run;
proc aceclus data=nl p=.02 short; var SepalLength SepalWidth PetalLength PetalWidth; run;

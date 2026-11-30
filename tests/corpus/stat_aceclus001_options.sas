/* expect-rc: 1
 * STAT-ACECLUS-001: PREFIX=, CONVERGE=, MAXITER= and the unlabeled listing
 * layout on SASHELP.IRIS (public data), checked token for token against a
 * batched SAS 9.4 run (2026-11-28): Converge 0.0100, three iterations then
 * "WARNING: Iteration limit exceeded.", per-column coefficient decimals
 * (0.03993, -10.8172), canonical names abc1-abc4; without labels the Label
 * columns are omitted.
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
title 'R1 prefix converge maxiter';
proc aceclus data=sashelp.iris p=.02 prefix=abc converge=0.01 maxiter=3 out=o1; var SepalLength SepalWidth PetalLength PetalWidth; run;
title 'R2 nolabel full';
data nl; set sashelp.iris; attrib _all_ label=' '; run;
proc aceclus data=nl p=.02; var SepalLength SepalWidth PetalLength PetalWidth; run;

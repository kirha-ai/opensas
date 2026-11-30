/* expect-rc: 2
 * STAT-DATASET-002: TYPE=BOXPLOT data sets are written by the PLOT statement
 * option OUTBOX= of PROC BOXPLOT (SAS 9.4 verified: TYPE=BOXPLOT member).
 * The writer is not implemented (STAT-BOXPLOT-004); it must fail visibly
 * (D-009 gap). Invented data.
 */
data a; input g y @@; datalines;
1 5 1 3 1 4 2 7 2 9
;
ods graphics on;
proc boxplot data=a; plot y*g / outbox=ob; run;
ods graphics off;

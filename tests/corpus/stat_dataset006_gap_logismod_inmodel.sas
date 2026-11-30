/* expect-rc: 2
 * STAT-DATASET-006: PROC LOGISTIC INMODEL= reads TYPE=LOGISMOD (S154 Appendix A, PDF
 * p. 10891); it is a STAT-LOGISTIC-019 gap (D-009), never a silent refit.
 * Invented data.
 */
data b; input r x @@; datalines;
0 1 0 2 1 3 0 4 1 5 1 6 0 7 1 8
;
data m(type=logismod); set b; run;
proc logistic inmodel=m; score data=b out=s; run;

/* expect-rc: 2
 * STAT-DATASET-006: TYPE=LOGISMOD (S154 Appendix A, PDF p. 10891) is produced by PROC
 * LOGISTIC OUTMODEL= (SAS 9.4 run: _TYPE_ _NAME_ _CATEGORY_ _NAMEIDX_ _CATIDX_
 * _MISC_). OUTMODEL= is a STAT-LOGISTIC-019 gap (D-009).
 * Invented data.
 */
data b; input r x @@; datalines;
0 1 0 2 1 3 0 4 1 5 1 6 0 7 1 8
;
proc logistic data=b outmodel=m noprint; model r(event='1')=x; run;

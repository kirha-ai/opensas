/* expect-rc: 2
 * STAT-DATASET-006: TYPE=MIXED (S154 Appendix A, PDF p. 10891) is produced by PROC DISCRIM
 * POOL=TEST OUTSTAT= (SAS 9.4 run: LINEAR or QUAD rows depending on the
 * homogeneity test). POOL=TEST/OUTSTAT= are STAT-DISCRIM-007/-010 gaps (D-009).
 * Invented data.
 */
data a; input g $ x y @@; datalines;
A 1 2 A 2 3 A 3 3 A 2 1 B 6 7 B 7 9 B 8 7 B 7 6
;
proc discrim data=a pool=test outstat=m noprint; class g; var x y; run;

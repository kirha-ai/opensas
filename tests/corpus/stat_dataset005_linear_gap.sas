/* expect-rc: 2
 * STAT-DATASET-005: TYPE=LINEAR data sets (S154 Appendix A, PDF p. 10890) are
 * produced by PROC DISCRIM OUTSTAT= with METHOD=NORMAL POOL=YES. OUTSTAT= is
 * not implemented yet (STAT-DISCRIM-007), so it must fail visibly (D-009 gap)
 * rather than write a data set without the _TYPE_='LINEAR' rows. Invented data.
 */
data a; input g $ x y @@; datalines;
A 1 2 A 2 1 A 3 4 A 2 2 B 4 3 B 5 6 B 6 5 B 5 7
;
proc discrim data=a outstat=lin method=normal pool=yes noprint; class g; var x y; run;

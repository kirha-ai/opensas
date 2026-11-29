/* expect-rc: 2
 * STAT-DATASET-006: TYPE=QUAD (S154 Appendix A, PDF p. 10891) is produced by PROC DISCRIM
 * POOL=NO OUTSTAT= (SAS 9.4 run: _TYPE_ N MEAN PRIOR CSSCP .. LNDETERM, then per
 * class QUAD rows _NAME_=var.., _LINEAR_, _CONST_). POOL=NO and OUTSTAT= are not
 * implemented (STAT-DISCRIM-004/-007), so the step fails visibly (D-009).
 * Invented data.
 */
data a; input g $ x y @@; datalines;
A 1 2 A 2 3 A 3 3 A 2 1 B 6 7 B 7 9 B 8 7 B 7 6
;
proc discrim data=a pool=no outstat=q noprint; class g; var x y; run;

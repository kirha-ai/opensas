/* expect-rc: 1 */
/* S154 physical pp.8593-8595 with interactive DELETE. Real SAS 9.4
   (2026-11-28, probes M1/M2): DELETE scans its list in order. "delete x z"
   with z restricted logs "NOTE: Variable x is deleted." then "ERROR: Variable
   z cannot be deleted because it is used in a RESTRICT statement.", relabels
   MODEL1.1 and refits without x keeping z=0; "delete z x" stops at z, so x
   is kept and the refit equals the original. Invented data. */
ods graphics off;
data s5;
input x z v y;
datalines;
-2 -1 1 6
-1 -2 3 8
1 2 2 10
2 1 5 16
3 -1 4 9
;
proc reg data=s5; model y=x z v; restrict z=0; run; delete x z; print; run; quit;
proc reg data=s5; model y=x z v; restrict z=0; run; delete z x; print; run; quit;

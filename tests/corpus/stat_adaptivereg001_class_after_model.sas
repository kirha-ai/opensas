/* expect-rc: 1
 * STAT-ADAPTIVEREG-001: "If the CLASS statement is used, it must appear
 * before the MODEL statement" (Chapter 28, CLASS Statement). SAS stops the
 * step with "ERROR: CLASS statement must precede the MODEL statement."
 * A user error, not a gap. Invented data.
 */
data d;
input n x y;
datalines;
1 0.1 1.2
2 0.2 2.3
1 0.3 2.9
;
run;
proc adaptivereg data=d;
model y = n x;
class n;
run;

/* expect-rc: 2
 * STAT-GAMPL-001 loud gap: the roles (FREQ, WEIGHT, ID) and selection are
 * implemented, but SPLINE() effects need the penalized likelihood estimation
 * of STAT-GAMPL-002/004 and OUTPUT is STAT-GAMPL-008. The step must fail
 * visibly (D-009 gap) without a partial listing. Invented data.
 */
data d;
input y x f w;
datalines;
1 1 1 1
2 2 2 1
3 4 1 2
4 3 1 1
5 6 1 1
;
run;
proc gampl data=d seed=12345;
model y = spline(x);
freq f;
weight w;
id x;
output out=pred;
run;

/* expect-rc: 2
 * STAT-HPSPLIT-001: PROC HPSPLIT declarations, CLASS/ID/WEIGHT roles,
 * basic options and the missing-value rules are accepted, but tree growth
 * and pruning (STAT-HPSPLIT-002) are not implemented; the step must fail
 * visibly (D-009 gap) without printing any table. Invented data.
 */
data d;
input y x1 x2 c $ w id;
datalines;
1 1 5 a 1 1
2 2 4 b 2 2
3 3 3 a 1 3
4 4 2 b 1 4
5 5 1 a 1 5
6 6 7 b 1 6
;
run;
proc hpsplit data=d cvmethod=none maxdepth=3 minleafsize=1 seed=7;
class c;
model y = x1 x2 c;
id id;
weight w;
run;

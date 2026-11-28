/* expect-rc: 2
 * STAT-ADAPTIVEREG-001: PROC ADAPTIVEREG declarations, CLASS/WEIGHT/FREQ/BY
 * roles and observation selection are accepted, but the adaptive regression
 * spline fit (STAT-ADAPTIVEREG-002) is not implemented; the step must fail
 * visibly (D-009 gap) without printing Model Information, Fit Controls or
 * the observation counts alone. Invented data.
 */
data d;
input g x c $ w f y;
datalines;
1 0.1 a 1 1 1.2
1 0.2 b 2 2 2.3
1 0.3 a 1 1 2.9
1 0.4 b 1 1 4.1
1 0.5 a 1 1 5.2
2 0.1 a 1 1 1.0
2 0.2 b 1 1 2.1
2 0.3 a 1 1 3.3
2 0.4 b 1 1 3.9
;
run;
proc adaptivereg data=d;
by g;
class c;
model y = c x / maxbasis=11;
weight w;
freq f;
run;

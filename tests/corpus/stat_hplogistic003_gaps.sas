/* expect-rc: 2
 * STAT-HPLOGISTIC-003: valid CLASS / MODEL requests outside the verified
 * scope fail visibly with no listing: CLASS MISSING/TRUNCATE, nested and polynomial
 * effects, products of continuous variables, an empty CLASS*CLASS cell,
 * a repeated interaction, EVENT= with REF=, ORDER=FREQ with tied counts,
 * other MODEL options, events/trials and ORDER=INTERNAL for a formatted
 * response. Invented data.
 */
options nosyntaxcheck;
data two;
input y x z c $ k $ f;
datalines;
0 1 2 a u 1
1 2 1 b v 1
0 3 4 a v 1
1 4 3 b u 1
0 5 2 a u 1
1 6 5 b v 1
;
data cell;
set two;
if c = 'a' and k = 'v' then delete;
run;
data fmt;
set two;
format y 1.;
run;
proc hplogistic data=two; class c / missing; model y = c x; run;
proc hplogistic data=two; class c / truncate; model y = c x; run;
proc hplogistic data=two; class c; model y = x(c); run;
proc hplogistic data=two; model y = x*x; run;
proc hplogistic data=two; model y = x*z; run;
proc hplogistic data=cell; class c k; model y = c*k; run;
proc hplogistic data=two; class c; model y = c*x x*c; run;
proc hplogistic data=two; model y(event='1' ref='0') = x; run;
proc hplogistic data=two; model y(order=freq) = x; run;
proc hplogistic data=two; model y = x / offset=z; run;
proc hplogistic data=two; model y/f = x; run;
proc hplogistic data=fmt; model y(order=internal) = x; run;

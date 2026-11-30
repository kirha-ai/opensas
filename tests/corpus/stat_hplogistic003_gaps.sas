/* expect-rc: 2
 * STAT-HPLOGISTIC-003: valid CLASS / MODEL requests outside the verified
 * scope fail visibly with no listing: CLASS MISSING, TRUNCATE=n, a
 * continuous variable nested in two CLASS variables, a repeated CLASS
 * variable in an effect, products of different continuous variables, an
 * empty cell of a CLASS*CLASS*continuous interaction, an effect written both
 * nested and crossed, ORDER=FREQ with tied response counts, a CLASS
 * variable as OFFSET=, events/trials and ORDER=FREQINTERNAL for a
 * formatted CLASS variable.
 * Invented data. (Nested x(c), bar, x*x, an empty CLASS*CLASS cell, a
 * repeated interaction, EVENT= with REF=, bare TRUNCATE and OFFSET= are
 * verified against SAS 9.4 by stat_hplogistic003_effect_forms.sas and
 * stat_hplogistic003_more_options.sas.)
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
proc hplogistic data=two; class c / truncate=4; model y = c x; run;
proc hplogistic data=two; class c k; model y = x(c k); run;
proc hplogistic data=two; class c; model y = c*c; run;
proc hplogistic data=two; model y = x*z; run;
proc hplogistic data=cell; class c k; model y = c*k*x; run;
proc hplogistic data=two; class c; model y = x(c) c*x; run;
proc hplogistic data=two; model y(order=freq) = x; run;
proc hplogistic data=two; class f; model y = x / offset=f; run;
proc hplogistic data=two; model y/f = x; run;
proc hplogistic data=two; format c $1.; class c(order=freqinternal); model y = c x; run;

/* expect-rc: 2
 * STAT-BGLIMM-001: PROC BGLIMM declarations, basic options, CLASS / MODEL
 * events/trials / RANDOM SUBJECT= roles, MISSING= selection and BY are
 * checked, but every listing continues with posterior summaries drawn from
 * the SAS random stream, which opensas does not reproduce. The step must
 * fail visibly (D-009 gap) with no partial listing and no estimate.
 * Invented binomial data in two BY groups with one missing response.
 */
data trial;
input g center grp $ n events;
datalines;
1 1 A 20 5
1 1 B 21 9
1 2 A 18 .
1 2 B 19 7
2 3 A 15 2
2 3 B 16 6
;
run;
proc bglimm data=trial seed=7 nmc=50 nbi=10 thin=1 missing=cc samebyseed plots=none;
by g;
class center grp;
model events/n = grp / noint;
random int / subject=center;
run;

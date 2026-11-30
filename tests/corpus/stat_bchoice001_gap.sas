/* expect-rc: 2
 * STAT-BCHOICE-001: PROC BCHOICE declarations, basic options, CLASS/MODEL
 * CHOICESET=/RANDOM roles, choice sets and BY are checked, but every listing
 * continues with posterior sampling from the SAS random stream
 * (STAT-BCHOICE-002), which opensas does not reproduce. The step must fail
 * visibly (D-009 gap) with no partial listing and no estimate. Invented
 * three-alternative choice data in two BY groups.
 */
data choice;
input g set y price;
datalines;
1 1 1 0.5
1 1 0 1.5
1 1 0 2.5
1 2 0 0.7
1 2 1 1.1
1 2 0 2.0
2 3 0 0.2
2 3 0 1.0
2 3 1 3.0
;
run;
proc bchoice data=choice seed=1 nmc=100 nbi=10 thin=1 nthreads=1 plots=none;
by g;
class set;
model y = price / choiceset=(set);
run;

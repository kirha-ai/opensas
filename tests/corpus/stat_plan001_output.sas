/* STAT-PLAN-001: OUTPUT OUT= (one observation per plan cell) and OUT= with
 * DATA= (the factor values of each input observation are a plan position;
 * values that are not integers 1..m pass through unchanged), the empty
 * DATA= input, NOPRINT, the start/end seed NOTEs, a PROC PLAN step without
 * FACTORS (only the seed NOTEs) and a clock-derived seed (no SEED=). Expected values: SAS 9.4
 * (SAS/STAT 15.4) runs of these statements (the Unrandomized program is the
 * User's Guide "Randomly Assigning Subjects to Treatments" example).
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
title;
proc plan seed=27371; factors a=2 b=3 / noprint; output out=o; run;
proc print data=o; run;
data e; set o; stop; run;
proc plan seed=27371; factors a=2 b=3 / noprint; output data=e out=o2; run;
data d; input a b c $; datalines;
1 1 x
2 . y
5 1 z
1.5 2 w
3 2 v
;
proc plan seed=1; factors a=3 b=2 / noprint; output data=d out=o3; run;
proc print data=o3; run;
proc plan seed=1; factors a=3 / noprint; output out=o5; run;
data Unrandomized;
do Unit=1 to 12;
if (Unit <= 6) then Treatment=1;
else Treatment=2;
output;
end;
run;
proc plan seed=27371; factors Unit=12 / noprint; output data=Unrandomized out=Randomized; run;
proc sort data=Randomized; by Unit; run;
proc print data=Randomized; run;
proc plan seed=27371; factors Unit=12 / noprint;
treatments Treatment=12 cyclic (1 1 1 1 1 1 2 2 2 2 2 2);
output out=R2; run;
proc print data=R2; run;
proc plan seed=27371; run;
proc plan; factors a=3 / noprint; output out=clk; run;

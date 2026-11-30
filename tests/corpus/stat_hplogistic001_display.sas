/* STAT-HPLOGISTIC-001: display of large statistics: fit statistics from
 * 1000 to below 100000000, estimates and standard errors from 100 to below
 * 10000, t values and chi-squares of 1000 or more. (The same SAS run's
 * x3 = x/100000 models, -33189 / 1625.62 / -1581.4, take an ill-scaled
 * Newton path opensas gaps; their display rules are unit tested.) Invented data; expected = SAS 9.4
 * listing of this program (batched run 2026-11-29) with "Number of Threads"
 * 1 for the machine-specific 2 (STAT-HP-002).
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
title; footnote;
title "Large fit statistics and estimates";
data big;
do i = 1 to 400;
  x = mod(i * 7, 13);
  y = (mod(i * 11, 17) < 4 + x);
  x2 = x / 1000;
  x3 = x / 100000;
  f1 = 5; f2 = 300; f3 = 3000; f4 = 30000;
  output;
end;
run;
proc hplogistic data=big; model y = x2; run;
proc hplogistic data=big; model y = x2; freq f2; run;
proc hplogistic data=big; model y = x; freq f3; run;

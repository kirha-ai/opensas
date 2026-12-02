/* PROC FREQ EXACT with MC: the Monte Carlo estimates follow the table of
   the asymptotic test as a table of their own (SAS 9.4 M9 ODS objects
   PearsonChiSqMC, LRChiSqMC, MHChiSqMC, FishersExactMC, OneWayChiSqMC,
   OneWayLRChiSqMC, TauBMC, TauCMC, SomersDCRMC, SomersDRCMC, PearsonCorrMC,
   SpearmanCorrMC, TrendTestMC, JTTestMC, SymmetryMC, KappaMC, WtKappaMC;
   Base SAS Procedures Guide: Statistical Procedures, FREQ, "ODS Table
   Names", pp. 248-252). The test table names its statistic as with an exact
   test ("Tau-b (t)", "Statistic (JT)", "Estimate (K)"), and the chi-square
   table ends with "Asymptotic Pr > ChiSq".
   The tests are simulated in the order of the listing: chi-square tests,
   Fisher, the measures (the four concordance measures share one sample),
   trend, Jonckheere-Terpstra, symmetry, kappa, weighted kappa. Each table
   shows the seed its simulation started from (the weighted kappa table the
   seed it ended with), so the seeds below pin that order.
   Order, wording, estimates and seeds are real SAS 9.4 M9 output; column
   positions are the house layout. Invented counts. */
options nodate nonumber;
ods graphics off;
data u; input a b n @@; datalines;
1 1 5 1 2 3 1 3 2 2 1 2 2 2 6 2 3 4 3 1 1 3 2 3 3 3 7
;
data t23; input r d n @@; datalines;
1 1 9 1 2 7 1 3 3 2 1 4 2 2 8 2 3 12
;
title 'Chi-square tests';
proc freq data=u; weight n; tables a*b / chisq; exact chisq / mc seed=7 n=2000; run;
title 'Fisher test without CHISQ';
proc freq data=u; weight n; tables a*b; exact fisher / mc seed=7 n=2000; run;
title 'One-way: only the Pearson test is simulated';
proc freq data=u; weight n; tables a / chisq(lrchi); exact chisq / mc seed=7 n=2000; run;
title 'One-way likelihood ratio test';
proc freq data=u; weight n; tables a / chisq(lrchi); exact lrchi / mc seed=7 n=2000; run;
title 'Every simulated test of a 3x3 table';
proc freq data=u; weight n; tables a*b / chisq measures jt agree;
  exact pchi lrchi mhchi fisher jt symmetry kappa wtkappa kentb stutc smdcr smdrc pcorr scorr / mc seed=7 n=2000; run;
title 'Trend and JT after the measures';
proc freq data=t23; weight n; tables r*d / chisq measures trend jt;
  exact fisher pchi kentb scorr pcorr trend jt / mc seed=7 n=2000; run;
title 'ODS SELECT of Monte Carlo tables';
ods select TauBMC KappaTest KappaMC;
proc freq data=u; weight n; tables a*b / measures agree; exact kappa kentb pcorr / mc seed=7 n=2000; run;

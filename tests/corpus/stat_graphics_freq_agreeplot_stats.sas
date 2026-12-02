/* FEAT-base-stat-graphics: AGREEPLOT(STATS) writes B_N, Kappa, Wt Kappa and N
 * into the agreement plot (Statistical Procedures p.128; texts and formats
 * of SAS template Base.Freq.Graphics.AgreePlot: 6.4 and BEST7.). Values of
 * SAS 9.4M9 for the 3 x 3 table: B_N 0.41397849462366 (ODS table BnMeasure),
 * kappa 0.4462, weighted kappa 0.4686, N 24. A 2 x 2 table has no weighted
 * kappa line (B_N = 41/72). The global form PLOTS(STATS)= reaches the
 * agreement plot too. Invented counts. */
options nodate nonumber;
ods listing gpath="%sysfunc(pathname(work))";
data k; input a b n @@; datalines;
1 1 5 1 2 2 1 3 3 2 1 1 2 2 4 2 3 2 3 1 0 3 2 1 3 3 6
;
data k2; input a b n @@; datalines;
1 1 5 1 2 2 2 1 1 2 2 4
;
ods graphics on;
proc freq data=k; weight n; tables a*b / agree noprint plots(only)=agreeplot(stats); run;
proc freq data=k2; weight n; tables a*b / agree noprint plots(only)=agreeplot(stats); run;
proc freq data=k; weight n; tables a*b / agree noprint plots(only stats)=agreeplot; run;
proc freq data=k; weight n; tables a*b / agree noprint plots(only)=agreeplot; run;

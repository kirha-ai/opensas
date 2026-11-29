/* STAT-ODSSEL-001: ODS SELECT/EXCLUDE of PROC GENMOD objects (events/trials,
   CLASS, NOINT) and of whole-listing Base procedures. Invented data. Expected
   listing: a real SAS 9.4 run of these steps (2026-11-29), each page's leading
   blank line dropped (opensas prints none). Steps whose selection SAS does not
   produce print nothing at all, title included. Q4 uses a two-dimensional
   TABLE (opensas lacks one-dimensional tables); the run used `table c;`. */
options nocenter;
data e; input c $ r n x; datalines;
a 3 10 1
a 5 12 2
b 7 11 3
b 2 9 4
c 6 10 5
c 8 13 6
;
title 'P1 select ClassLevels';
ods select ClassLevels;
proc genmod data=e; class c; model r/n = c / dist=binomial; run;
title 'P2 select ModelInfo ParameterEstimates';
ods select ModelInfo ParameterEstimates;
proc genmod data=e; class c; model r/n = c / dist=binomial; run;
title 'P3 exclude ClassLevels ModelFit';
ods exclude ClassLevels ModelFit;
proc genmod data=e; class c; model r/n = c / dist=binomial; run;
title 'P4 select NObs ResponseProfile ConvergenceStatus';
ods select NObs ResponseProfile ConvergenceStatus;
proc genmod data=e; class c; model r/n = c / dist=binomial; run;
title 'P6 noint select LagrangeStatistics';
ods select LagrangeStatistics;
proc genmod data=e; model r/n = x / dist=binomial noint; run;
title 'P8 print under ClassLevels';
ods select ClassLevels;
proc print data=e; run;
title 'P9 means under ClassLevels';
ods select ClassLevels;
proc means data=e; var r; run;
title 'P10 exclude Genmod.ClassLevels path';
ods exclude Genmod.ClassLevels;
proc genmod data=e; class c; model r/n = c / dist=binomial; run;
title 'P11 select none';
ods select none;
proc genmod data=e; class c; model r/n = c / dist=binomial; run;
title 'Q3 report'; ods select ClassLevels; proc report data=e; run;
title 'Q4 tabulate'; ods select ClassLevels; proc tabulate data=e; class c; var r; table c, r; run;
title 'Q5 sql'; ods select ClassLevels; proc sql; select * from e; quit;
title 'Q7 listing select'; ods listing select ParameterEstimates; proc genmod data=e; class c; model r/n = c / dist=binomial; run;

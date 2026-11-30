/* STAT-ODSSEL-001: ODS SELECT/EXCLUDE of PROC GENMOD objects for a binary
   response (the modeling note is omitted under SELECT, kept after the Response
   Profile under EXCLUDE) and DIST=NORMAL. Invented data. Expected listing: a
   real SAS 9.4 run of this program (2026-11-29), each page's leading blank
   line and the blank before each page dropped (opensas prints neither). */
options nocenter linesize=132;
data y; input c $ y x; datalines;
a 1 1
a 0 2
b 1 3
b 0 4
c 1 5
c 0 6
c 1 2
a 0 5
a 1 6
b 1 1
c 0 3
b 0 2
;
title 'R1 binary select ResponseProfile ModelFit';
ods select ResponseProfile ModelFit;
proc genmod data=y; class c; model y = c x / dist=binomial; run;
title 'R2 binary exclude ClassLevels';
ods exclude ClassLevels;
proc genmod data=y; class c; model y = c x / dist=binomial; run;
title 'R3 normal select ParameterEstimates';
ods select ParameterEstimates;
proc genmod data=y; model y = x; run;
title 'R4 normal exclude ModelInfo ModelFit';
ods exclude ModelInfo ModelFit;
proc genmod data=y; model y = x; run;

/* STAT-SURVEYFREQ-001: STRATA / LIST (Stratum Information) for character,
   several, missing (MISSING) and long-named STRATA variables, without CLUSTER
   and with NOSUMMARY; PAGE with NOSUMMARY, STRATA / LIST and NOMCAR (each
   table on its own page); ROW percentages with a zero-frequency cell.
   Expected listing: real SAS 9.4 / SAS/STAT 15.4 run of this program (batched
   reference run, 2026-11-29; blank lines at step boundaries dropped per the
   corpus convention). Data: invented. */
options nodate nonumber nocenter linesize=160 pagesize=max;
title; footnote;
data t;
input h c w a b @@;
datalines;
1 1 2 1 1 1 1 2 1 2 1 2 3 2 1 1 2 3 1 1 2 1 1 2 2 2 1 1 1 1 2 2 4 2 2 2 2 4 2 1 2 2 1 3 2 2 1 5 3 1
;
data t2; set t; length region $9 longstratumname 8 lsn $3; region=ifc(h=1,'north','southeast'); longstratumname=h*1000; lsn=put(h,1.); run;
data tz; set t; if a=3 and b=2 then delete; run;
data tsm; set t; if _n_=2 then h=.; run;
data tm; set t; if _n_=2 then a=.; run;
title 'R1 LISTCHAR'; proc surveyfreq data=t2; strata region / list; cluster c; weight w; tables a*b; run;
title 'R2 LISTTWO'; proc surveyfreq data=t2; strata region h / list; cluster c; weight w; tables a*b; run;
title 'R3 LISTNOCL'; proc surveyfreq data=t; strata h / list; weight w; tables a*b; run;
title 'R4 LISTNOSUM'; proc surveyfreq data=t nosummary; strata h / list; cluster c; weight w; tables a*b; run;
title 'R5 LISTLONG'; proc surveyfreq data=t2; strata longstratumname lsn / list; cluster c; weight w; tables a*b; run;
title 'R6 MISSSTRATALIST'; proc surveyfreq data=tsm missing; strata h / list; cluster c; weight w; tables a*b; run;
title 'R7 PAGENOSUM'; proc surveyfreq data=t page nosummary; strata h; cluster c; weight w; tables a*b; run;
title 'R8 LISTPAGE'; proc surveyfreq data=t page; strata h / list; cluster c; weight w; tables a*b; run;
title 'R9 PAGENOSUMLIST'; proc surveyfreq data=t page nosummary; strata h / list; cluster c; weight w; tables a*b; run;
title 'R10 PAGENOMCAR'; proc surveyfreq data=tm page nomcar; strata h; cluster c; weight w; tables a*b; run;
title 'R11 ZEROROW'; proc surveyfreq data=tz; strata h; cluster c; weight w; tables a*b / row; run;

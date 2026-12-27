/* GAP-lifetestmore: ODS OUTPUT SurvivalPlot= shapes that were loud gaps. A single STRATA
 * level (one-sample layout with STRATUM, then Stratum2 and StratumNum = 1; SAS leaves
 * Stratum2 filled with null characters, opensas writes blanks and logs a NOTE), a missing
 * STRATA level under / MISSING (numeric `.`, character blank), events plus censoring at
 * the last time, a censored zero time, and noninteger weights. The format of the weighted
 * AtRisk and Event shows three significant digits of the widest weighted total (5 -> 4.2,
 * 165 -> 3., 1500 -> 4., 0.05 -> 5.4, 9.95 -> 4.2, 10000 -> 5., 99.95 -> 4.1).
 * Invented data. Expected rows: SAS 9.4 / SAS/STAT 15.4 listing of this exact program
 * (the GPATH= statement only lets a batch SAS session write its images); in the two
 * single-level data sets the SAS listing line ends at the null characters, so the
 * trailing StratumNum 1 of those rows is the value a DATA step reads.
 */
title;
options nodate nonumber nocenter linesize=160 pagesize=max;
%macro meta(ds);
title "&ds";
proc contents data=&ds out=_c(keep=varnum name type length format formatl formatd label memlabel) noprint; run;
proc sort data=_c; by varnum; run;
proc print data=_c noobs; var memlabel name type length format formatl formatd label; run;
proc print data=&ds; format _numeric_ best16.; run;
%mend;
ods listing gpath="%sysfunc(pathname(work))";
ods graphics on;
data lt;
  length c3 $8 c4 $12;
  do i = 1 to 10;
    t = mod(i*5, 13) + 1; c = (mod(i, 4) = 0); g = 1; c3 = 'yes'; g2 = mod(i,2); k = (i > 5);
    w = 0.5 + mod(i, 3)/4;
    c4 = ifc(i <= 3, " ", "yes");
    output;
  end;
  drop i;
run;
data lm; set lt; if _n_ <= 3 then g2 = .; run;
data le; set lt; output; if _n_ = 1 then do; t = 13; c = 1; output; t = 13; c = 0; output; end; run;
data lz; set lt; output; if _n_ = 1 then do; t = 0; c = 1; output; end; run;
ods output SurvivalPlot=p1; proc lifetest data=lt notable; time t*c(1); strata g; run;
%meta(p1)
ods output SurvivalPlot=p2; proc lifetest data=lt notable; time t*c(1); strata c3; run;
%meta(p2)
ods output SurvivalPlot=p6; proc lifetest data=lm notable; time t*c(1); strata g2 / missing; run;
%meta(p6)
ods output SurvivalPlot=p7; proc lifetest data=le notable; time t*c(1); run;
%meta(p7)
ods output SurvivalPlot=p9; proc lifetest data=lz notable; time t*c(1); run;
%meta(p9)
ods output SurvivalPlot=p11; proc lifetest data=lt notable; time t*c(1); weight w; run;
%meta(p11)
ods output SurvivalPlot=p12; proc lifetest data=lt notable; time t*c(1); weight w; strata g2; run;
%meta(p12)
data lz2; set lz; output; if _n_ = 1 then do; t = 0; c = 0; output; end; run;
ods output SurvivalPlot=p10; proc lifetest data=lz2 notable; time t*c(1); run;
%meta(p10)
ods output SurvivalPlot=p13; proc lifetest data=lt notable; time t*c(1); strata c4 / missing; run;
%meta(p13)
data lw;
  do i = 1 to 5;
    t = mod(i*5, 13) + 1; c = (mod(i, 4) = 0);
    i1 = 1; i30 = 30 + i; i300 = 300; f005 = 0.01; f9 = 1.99; i2000 = 2000; f99 = 19.99;
    output;
  end;
  drop i;
run;
%macro fm(ds, w);
ods output SurvivalPlot=&ds; proc lifetest data=lw notable; time t*c(1); weight &w; run;
proc contents data=&ds out=_c(keep=name format formatl formatd) noprint; run;
title "&ds &w";
proc print data=_c noobs; where name in ('AtRisk', 'Event'); var name formatl formatd; run;
%mend;
%fm(q1, i1) %fm(q2, i30) %fm(q3, i300) %fm(q5, f005) %fm(q6, f9) %fm(q7, i2000) %fm(q8, f99)

/* GAP-graphodsoutput: ODS OUTPUT data sets of graph objects. PRINCOMP ScreePlot= (with and
 * without BY) and LIFETEST SurvivalPlot= (one sample, numeric and character STRATA, FREQ, BY,
 * BY with STRATA; an event and a censoring at one time, a censored last time): column
 * names, types, lengths, formats, labels and data set labels from PROC CONTENTS, values at
 * BEST16. Invented data. Expected words: SAS 9.4 / SAS/STAT 15.4 listing of this exact
 * program (the GPATH= statement only lets a batch SAS session write its images).
 */
title;
options nodate nonumber nocenter linesize=160 pagesize=max;
%macro meta(ds);
proc contents data=&ds out=_c(keep=varnum name type length format formatl formatd label memlabel) noprint; run;
proc sort data=_c; by varnum; run;
proc print data=_c noobs; var memlabel name type length format formatl formatd label; run;
proc print data=&ds; format _numeric_ best16.; run;
%mend;
ods listing gpath="%sysfunc(pathname(work))";
ods graphics on;
data pc;
  do i = 1 to 12;
    x = i; y = mod(i*7, 5) + i/3; z = mod(i*3, 4) - i/5; u = sqrt(i) + mod(i,2);
    g = (i > 6);
    output;
  end;
run;
ods output ScreePlot=sp1;
proc princomp data=pc; var x y z u; run;
%meta(sp1)
ods output ScreePlot=sp2;
proc princomp data=pc; var x y z; by g; run;
%meta(sp2)
data lt;
  length c3 $8;
  do i = 1 to 14;
    t = mod(i*5, 13) + 1; c = (mod(i, 4) = 0); g = mod(i, 2); f = 1 + mod(i, 2); b = (i > 7);
    c3 = ifc(g, 'yes', 'no');
    output;
  end;
  t = 6; c = 1; g = 0; c3 = 'no'; output;
  t = 12; c = 1; g = 1; c3 = 'yes'; output;
  drop i;
  label t = 'Days to event';
run;
ods output SurvivalPlot=s1;
proc lifetest data=lt; time t*c(1); run;
%meta(s1)
ods output SurvivalPlot=s2;
proc lifetest data=lt; time t*c(1); strata g; run;
%meta(s2)
ods output SurvivalPlot=s5;
proc lifetest data=lt notable; time t*c(1); strata c3; run;
%meta(s5)
ods output SurvivalPlot=s7;
proc lifetest data=lt notable; time t*c(1); freq f; run;
%meta(s7)
data big;
  do i = 1 to 120;
    t = mod(i*37, 101) + 1; c = (mod(i, 6) = 0); k = (i > 110); h = mod(i, 2);
    output;
  end;
  drop i;
run;
proc sort data=big; by k; run;
ods output SurvivalPlot=s8;
proc lifetest data=big notable; time t*c(1); by k; run;
%meta(s8)
proc sort data=lt out=lts; by b; run;
ods output SurvivalPlot=s9;
proc lifetest data=lts notable; time t*c(1); strata g; by b; run;
%meta(s9)

/* EXACT RELRISK(METHOD=SCORE2): the two-sided p-value is not monotone in the
   ratio, so the accepted ratios can have gaps; the limit is the outermost
   boundary of the accepted set (pp. 189-190, 205). Eight invented tables on
   which the boundary nearest the estimate is 2% to 31% away from the limit.
   Expected values are SAS 9.4 M9 BEST32 output; the tolerance covers the
   documented search differences (src/stat/freq_exact_public.zig `warnRelRiskLimits`). */
options nodate nonumber linesize=120 pagesize=max nostimer nofullstimer;
data sample;
  input g r c n;
  datalines;
1 1 1 0
1 1 2 4
1 2 1 2
1 2 2 2
2 1 1 2
2 1 2 5
2 2 1 4
2 2 2 0
3 1 1 2
3 1 2 0
3 2 1 1
3 2 2 5
4 1 1 4
4 1 2 8
4 2 1 6
4 2 2 4
5 1 1 1
5 1 2 9
5 2 1 2
5 2 2 1
6 1 1 1
6 1 2 6
6 2 1 9
6 2 2 0
7 1 1 3
7 1 2 4
7 2 1 1
7 2 2 4
8 1 1 6
8 1 2 0
8 2 1 1
8 2 2 3
;
run;

ods output RelRisk1ExactCL=rr1 RelRisk2ExactCL=rr2;
proc freq data=sample;
  by g;
  weight n / zeros;
  tables r*c / relrisk alpha=.05 noprint;
  exact relrisk(method=score2 column=both);
run;
ods output close;
data limits;
  set rr1 rr2;
  length id $16;
  id = cats('T', g, '_', name1);
  if id in ('T1_XU_RRC1', 'T2_XU_RRC1', 'T3_XL_RRC1', 'T4_XL_RRC2', 'T5_XU_RRC1', 'T6_XL_RRC2',
            'T7_XU_RRC2', 'T8_XU_RRC2');
run;
proc sort data=limits; by id; run;
proc print data=limits noobs;
  var id nValue1; format nValue1 best32.;
run;

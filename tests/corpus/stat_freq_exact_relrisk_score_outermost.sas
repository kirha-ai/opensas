/* EXACT RELRISK, default METHOD=SCORE: the one-sided score p-values are not
   monotone in the ratio, so the accepted ratios can have gaps; each limit is
   the outermost boundary of the accepted set (pp. 189-190, 205). Six invented
   tables on which the boundary nearest the estimate is 16% to 37% away from
   the limit. Expected values are SAS 9.4 M9 BEST32 output; the tolerance
   covers the documented search differences (src/stat/freq_exact_public.zig `warnRelRiskLimits`). */
options nodate nonumber linesize=120 pagesize=max nostimer nofullstimer;
data sample;
  input g r c n;
  datalines;
1 1 1 5
1 1 2 8
1 2 1 0
1 2 2 13
2 1 1 6
2 1 2 5
2 2 1 0
2 2 2 6
3 1 1 0
3 1 2 9
3 2 1 5
3 2 2 5
4 1 1 1
4 1 2 1
4 2 1 2
4 2 2 6
5 1 1 4
5 1 2 3
5 2 1 0
5 2 2 2
6 1 1 0
6 1 2 7
6 2 1 1
6 2 2 1
;
run;

%macro limits(first, last, alpha, out);
ods output RelRisk1ExactCL=&out;
proc freq data=sample;
  where g between &first and &last;
  by g;
  weight n / zeros;
  tables r*c / relrisk alpha=&alpha noprint;
  exact relrisk;
run;
ods output close;
%mend;
%limits(1, 3, .1, low)
%limits(4, 6, .5, high)
data limits;
  set low high;
  length id $16;
  id = cats('T', g, '_', name1);
  if id in ('T1_XL_RRC1', 'T2_XL_RRC1', 'T3_XU_RRC1', 'T4_XL_RRC1', 'T5_XL_RRC1', 'T6_XU_RRC1');
run;
proc sort data=limits; by id; run;
proc print data=limits noobs;
  var id nValue1; format nValue1 best32.;
run;

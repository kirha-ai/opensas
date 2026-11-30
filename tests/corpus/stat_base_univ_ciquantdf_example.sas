/* Base SAS 9.4 Procedures Guide: Statistical Procedures, Example 4.10
   (pp. 487-488), Output 4.10.2: distribution-free 90% confidence limits for
   quantiles. n=75, so n*p is a half-integer at the 10% and 90% levels. SAS
   prints ranks 4/13 (limits 60.6, 62.7) and 63/72 (limits 66.6, 68.6) there;
   opensas used to print 3/12 and 64/73. Real SAS 9.4 reproduces the manual. */
options nodate nonumber;
data Heights;
label Height = 'Height (in)';
input Height @@;
datalines;
64.1 60.9 64.1 64.7 66.7 65.0 63.7 67.4 64.9 63.7
64.0 67.5 62.8 63.9 65.9 62.3 64.1 60.6 68.6 68.6
63.7 63.0 64.7 68.2 66.7 62.8 64.0 64.1 62.1 62.9
62.7 60.9 61.6 64.6 65.7 66.6 66.7 66.0 68.5 64.4
60.5 63.0 60.0 61.6 64.3 60.2 63.5 64.7 66.0 65.1
63.6 62.0 63.6 65.8 66.0 65.4 63.5 66.3 66.2 67.5
65.8 63.1 65.8 64.4 64.0 64.9 65.7 61.0 64.1 65.5
68.6 66.6 65.7 65.1 70.0
;
run;
title 'Analysis of Female Heights';
ods select Quantiles;
proc univariate data=Heights ciquantdf(alpha=.1);
var Height;
run;
proc univariate data=Heights noprint;
var Height;
output out=limits pctlpts=10 90 pctlpre=p cipctldf=(lowerpre=l upperpre=u alpha=.1);
run;
proc print data=limits noobs; run;

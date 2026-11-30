/* STAT-SURVEYPHREG-001: default convergence. SAS 9.4 stops the
   Newton-Raphson fit as soon as ABSGCONV=1E-5 (max |gradient|) holds, before
   GCONV=1E-8, and reports the estimate at that iterate (log NOTE
   "Convergence criterion (ABSGCONV=0.00001) satisfied."); iterating on to
   full convergence changes the sixth digit of the estimate and its error.
 * Invented data. Expected text: the SAS 9.4 (SAS/STAT 15.4) listing of this
   program (sasrun text output). */
options nosyntaxcheck nodate nonumber nocenter linesize=160 pagesize=max;
title;
data s;
input st psu w t c x;
datalines;
1 1 2 5.1 1 1.2
1 1 3 3.4 0 0.5
1 2 3 2.2 1 0.3
1 2 3 9.0 1 1.9
2 1 4 8.1 1 1.6
2 1 4 2.9 1 0.2
2 2 2 3.7 1 2.2
2 2 2 6.8 1 0.9
;
proc surveyphreg data=s; strata st; cluster psu; weight w; model t*c(0)=x; run;

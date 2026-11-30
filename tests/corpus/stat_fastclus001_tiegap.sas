/* expect-rc: 2
 * STAT-FASTCLUS-001: an observation equidistant (up to floating-point
 * rounding) from two seeds is assigned by SAS 9.4 with its own rounding; on
 * this invented data SAS's iteration-1 seed changes differ from an exact
 * nearest-seed rule, so the assignment is a loud D-009 gap, not a listing.
 */
options nodate nonumber nocenter;
title; footnote;
data g;
  do i=1 to 200;
    x1=mod(i*37,101); x6=mod(i*61,73)/5*7; output;
  end;
run;
proc fastclus data=g maxc=3 maxiter=2 conv=0 out=o;
  var x1 x6;
run;
proc print data=o; run;

/* expect-rc: 2
 * STAT-FASTCLUS-001: seed replacement while two or more seed pairs share the
 * minimum seed distance (exactly or up to rounding). SAS 9.4 numbered 4 of
 * these 40 clusters differently from a first-pair rule, so the step is a loud
 * D-009 gap and no OUT= data set is created. Invented data.
 */
options nodate nonumber nocenter;
title; footnote;
data g;
  do i=1 to 200;
    x1=mod(i*37,101); x2=mod(i*53,97)/3; output;
  end;
run;
proc fastclus data=g maxc=40 short out=o;
  var x1 x2;
run;
proc print data=o; run;

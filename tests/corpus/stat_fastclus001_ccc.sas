/* STAT-FASTCLUS-001: approximate expected over-all R-square and cubic
 * clustering criterion (Sarle 1983 p*: largest k <= min(p, c-1) with
 * s_k >= (s_1...s_k / c)^(1/k)) over dimensions 1-6, unequal and equal
 * variable scales, correlated variables, 2 to 40 clusters (c = n/5 boundary),
 * the Cluster column widening for MAXCLUSTERS= >= 10 (SHORT listings), and a
 * 30-iteration history with 4- and 5-decimal relative changes. Invented,
 * formula-generated data. Expected listings are SAS 9.4 output of these same
 * steps; blank lines follow the opensas listing convention.
 */
options nodate nonumber nocenter linesize=160 pagesize=max nobyline;
title; footnote;
data g;
  do i=1 to 200;
    x1=mod(i*37,101); x2=mod(i*53,97)/3; x3=mod(i*71,89)/10; x4=mod(i*29,83)/30;
    x5=mod(i*17,79)/100; x6=mod(i*61,73)/5*7; y=x1+0.5*x2; output;
  end;
run;
title 'B1 c2'; proc fastclus data=g maxc=2 short; var x1-x5; run;
title 'B1 c3'; proc fastclus data=g maxc=3 short; var x1-x5; run;
title 'B1 c4'; proc fastclus data=g maxc=4 short; var x1-x5; run;
title 'B1 c6'; proc fastclus data=g maxc=6 short; var x1-x5; run;
title 'B1 c10'; proc fastclus data=g maxc=10 short; var x1-x5; run;
title 'B2 c2'; proc fastclus data=g maxc=2 short; var x1 x6; run;
title 'B3 c3'; proc fastclus data=g maxc=3 short; var x1; run;
title 'B4 c8'; proc fastclus data=g maxc=8 short; var x1-x6; run;
title 'B4 c20'; proc fastclus data=g maxc=20 short; var x1-x6; run;
title 'B5 c3'; proc fastclus data=g maxc=3 short; var x1 y; run;
title 'B7 c3 it'; proc fastclus data=g maxc=3 maxiter=20 short; var x2 x3 x4; run;
title 'D2 small'; proc fastclus data=g maxc=4 replace=none maxiter=30 conv=0; var x1 x2 x3; run;

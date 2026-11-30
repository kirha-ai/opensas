/* expect-rc: 1
 * STAT-CAUSALMED-003: a CLASS treatment with more than two levels is a SAS user
 * error (SAS 9.4 probe 2026-11-29: "PROC CAUSALMED does not support
 * categorical treatment variable (c3) with more than 2 class levels."; SAS also
 * prints Model and Class Level tables first, only the error is kept).
 * Invented data.
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
title;
data a;
  input t m y c x;
  datalines;
0 0 2.1 0 1.2
0 0 3.4 1 0.5
0 1 4.0 0 2.2
0 0 1.7 1 1.9
0 1 5.2 0 0.3
0 0 2.9 1 1.1
0 1 3.8 2 2.5
0 0 2.2 3 0.8
1 1 6.1 2 1.4
1 0 3.3 4 2.0
1 1 5.9 3 0.9
1 1 7.2 1 1.6
1 0 4.1 0 2.8
1 1 6.6 2 0.4
1 0 2.8 1 1.3
1 1 5.5 5 2.1
0 1 3.1 0 1.0
1 0 3.9 2 1.7
0 0 2.6 1 0.6
1 1 6.8 3 2.4
;
data b; set a; yb = (y > 4); c3 = mod(_n_, 3); length g $8;
  if mod(_n_,2)=0 then g='alphaone'; else g='alphatwo';
run;
proc causalmed data=b; class c3 m; mediator m = c3; model y = c3 m; run;

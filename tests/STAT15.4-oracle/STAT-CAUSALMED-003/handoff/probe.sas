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
title 'P1 normal Y cont M bin T';
proc causalmed data=b; class t; mediator x = t; model y = t|x; covar c; run;
title 'P2 normal Y bin M cont T';
proc causalmed data=b; class m; mediator m = x; model y = x|m; covar c; run;
title 'P3 all continuous';
proc causalmed data=b; mediator c = x; model y = x|c; run;
title 'P4 binary Y cont M bin T';
proc causalmed data=b; class yb t; mediator x = t; model yb = t|x; run;
title 'P5 binary Y bin M cont T';
proc causalmed data=b; class yb m; mediator m = x; model yb = x|m; run;
title 'P6 three-level treatment';
proc causalmed data=b; class c3 m; mediator m = c3; model y = c3 m; run;
title 'P7 three-level mediator';
proc causalmed data=b; class t c3; mediator c3 = t; model y = t c3; run;
title 'P8 proc descending with ref';
proc causalmed data=b descending; class yb(ref=first) t m(ref='0'); mediator m = t; model yb = t m; run;
title 'P9 outcome order=freq';
proc causalmed data=b; class yb(order=freq) t m; mediator m = t; model yb = t m; run;
title 'P10 nested covar';
proc causalmed data=b; class t m c3; mediator m = t; model y = t m; covar x(c3); run;
title 'P11 covar x*x';
proc causalmed data=b; class t m; mediator m = t; model y = t m; covar x*x; run;
title 'P12 truncate';
proc causalmed data=b; class t m g / truncate=5; mediator m = t; model y = t m; covar g; run;
title 'P13 binary Y cont M cont T interaction cov';
proc causalmed data=b; class yb; mediator c = x; model yb = x|c; covar t; run;
title 'P14 covar at';
proc causalmed data=b; class t m c3; mediator m = t; model y = t m; covar c3|x@1; run;

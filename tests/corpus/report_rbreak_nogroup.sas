/* GAP-reportrest: RBREAK in a report without a GROUP or ORDER column, and the
   numeric missing literal in a COMPUTE block. Real SAS 9.4 M9 (SAS Studio)
   prints these lines (blank lines aside):
   - RBREAK AFTER|BEFORE / SUMMARIZE adds the summary line to a detail
     report: each analysis column its statistic (a numeric variable is an
     analysis SUM by default; MEAN when defined so), a character column and a
     numeric column defined DISPLAY blank; a computed column and a COMPUTE
     AFTER block with LINE work on it; _BREAK_ is '_RBREAK_' there;
   - on a report of analysis variables only (one row) the summary line
     repeats the row; with only a character column it is a blank line;
   - `if k = . then`, `x ne .`, `k > .` and `m = .;` are valid in a block. */
data d;
  input g $ k x y;
  datalines;
a 1 10 1.5
a 2 20 2.5
b 1 30 3.5
b 3 40 4.5
;
options ls=80 nocenter;
title 'B1'; proc report data=d nowd; column g k x y; rbreak after / summarize; run;
title 'B2'; proc report data=d nowd; column g k x y; rbreak before / summarize; run;
title 'B3'; proc report data=d nowd; column g k x y; define x/analysis mean; define y/display format=6.2; rbreak after / summarize;
  compute after; line 'total ' x.mean 8.2; endcomp; run;
title 'B4'; proc report data=d nowd; column g k x y z; define z/computed; rbreak after / summarize;
  compute z; z = x.sum * 2; endcomp; run;
title 'B5'; proc report data=d nowd; column g k x; define k/display; define x/display; rbreak after / summarize;
  compute g; if _break_ = '_RBREAK_' then g = 'All'; endcomp; run;
title 'B6'; proc report data=d nowd; column k x y; rbreak after / summarize; run;
title 'B7'; proc report data=d nowd; column g; rbreak after / summarize; run;
title 'B8'; proc report data=d nowd; column g k x; rbreak after / summarize; rbreak before / summarize; run;
title 'I1'; proc report data=d nowd; column k g x; define k/order; define g/order; define x/display;
  compute k; if k = . then k = 77; endcomp; run;
title 'I2'; proc report data=d nowd; column g k x m; define g/order; define m/computed;
  compute m; if x ne . and k > . then m = x + k; else m = .; endcomp; run;
title 'I3'; proc report data=d nowd; column g k x m; define g/order; define m/computed;
  compute m; if g = ' ' then m = .; else m = 1; endcomp; run;

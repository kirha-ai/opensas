/* compute-at-break: a COMPUTED column filled ON each BREAK/RBREAK SUMMARIZE row
   by a `compute after` block, evaluated over that row's AGGREGATED (summed)
   values. A bare analysis column is MISSING inside a compute block (its
   statistic is only reachable as revenue.sum), so pct = revenue / units is
   missing on the subtotal and grand-total rows as well as on the GROUP rows. */
data sales;
  input reg $ prod $ units revenue;
  datalines;
E A 2 10
E A 1 5
E B 2 10
W A 3 27
W B 2 18
;
run;

proc report data=sales nowd;
  column reg prod units revenue pct;
  define reg / group;
  define prod / group;
  define units / analysis sum;
  define revenue / analysis sum;
  define pct / computed;
  break after reg / summarize;
  rbreak after / summarize;
  compute after reg;
    pct = revenue / units;
  endcomp;
  compute after;
    pct = revenue / units;
  endcomp;
run;

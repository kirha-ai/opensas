/* PROC REPORT COLUMN aliases (SAS 9.4 runs, invented data).
   - `item=alias` is a column of its own: it reads the item, takes the DEFINE
     of the alias (usage, statistic, label); with no DEFINE its header is the
     variable name.
   - A compute block reads and assigns an alias column by the alias name.
   - A DEFINE that sets a usage for a name not in COLUMN only warns. */
data d;
  length grp $4;
  input grp $ val w;
  datalines;
a 1 10
a 2 20
b 3 30
;
run;
proc report data=d nowd; column grp val val=v2; define v2 / mean 'Alias'; run;
proc report data=d nowd; column grp val=v1 val=v2; define grp/group; define v1 / sum 'S'; define v2 / mean 'M'; run;
proc report data=d nowd; column grp val val=v2; run;
proc report data=d nowd; column grp val val=v2 tot; define v2 / mean; define tot / computed; compute tot; tot = v2 + val.sum; endcomp; run;
proc report data=d nowd; column grp val val=v2 tot; define grp / group; define v2 / mean; define tot / computed; compute tot; tot = v2*100 + val.sum; endcomp; run;
proc report data=d nowd; column grp grp=g2 val; define g2 / display 'G2'; run;
proc report data=d nowd; column grp val val=v2; define grp / order; define v2 / max 'Mx'; break after grp / summarize; rbreak after / summarize; run;
proc report data=d nowd; column grp val val=v2; compute v2; v2 = v2*10; endcomp; run;
proc report data=d nowd; column grp val; define zz / group; run;
proc report data=d nowd; column grp val; define w / mean 'W'; run;
proc report data=d nowd; column grp val; define tt / computed; run;
proc report data=d nowd; column grp val; define grp / group; define w / order descending; run;

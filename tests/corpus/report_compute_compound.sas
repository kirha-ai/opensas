/* PROC REPORT compute blocks over analysis columns (SAS 9.4 runs, invented data).
   - An analysis column is read and assigned by its compound name (val.sum,
     val.mean, w.n): on a detail row it is the row's statistic, on a GROUP row
     the group's, on a BREAK/RBREAK SUMMARIZE line the break's.
   - Assigning the bare analysis name (w = w*2) changes nothing; assigning the
     compound name (w.sum = w.sum*2) changes the cell.
   - A plain compute block runs on every row of a GROUP report; a repeated
     character GROUP value is blank inside the block.
   - _cN_ on an analysis column reads its cell value.
   - On a detail row an N statistic prints 1. */
data d;
  length grp $4;
  input grp $ val w;
  datalines;
a 1 10
a 2 20
b 3 30
;
run;
proc report data=d nowd; column grp val w tot; define tot / computed; compute tot; tot=val.sum+w.sum; endcomp; run;
proc report data=d nowd; column grp val w tot; define grp / group; define tot / computed; compute tot; tot=val.sum*2; endcomp; run;
proc report data=d nowd; column grp val w tot; define grp / group; define val / mean; define tot / computed; compute tot; tot=val.mean+w.sum; endcomp; run;
proc report data=d nowd; column grp val w; compute w; w=w*2; endcomp; run;
proc report data=d nowd; column grp val w; compute w; w.sum=w.sum*2; endcomp; run;
proc report data=d nowd; column grp val w; define grp / group; compute w; w.sum=w.sum+100; endcomp; run;
proc report data=d nowd; column grp val w tot; define grp / group; define tot / computed; compute tot; tot=val.sum+w.sum; endcomp; break after grp / summarize; rbreak after / summarize; run;
proc report data=d nowd; column grp val tot; define grp / group; define tot / computed; rbreak after / summarize; compute after; tot=val.sum*10; endcomp; run;
proc report data=d nowd; column val w tot; define tot / computed; compute tot; tot=val.sum/w.sum; endcomp; run;
proc report data=d nowd; column grp val tot; define tot / computed; compute tot; if val.sum > 1 then tot=1; else tot=0; endcomp; run;
proc report data=d nowd; column grp val; define grp / group; compute grp; grp='z'; endcomp; run;
proc report data=d nowd; column grp val w tot; define tot / computed; compute tot; tot=_c2_*100+_c3_; endcomp; run;
proc report data=d nowd; column grp val w tot; define val / mean; define w / n; define tot / computed; compute tot; tot=val.mean*100+w.n; endcomp; run;
proc report data=d nowd; column w val tot; define w / group; define tot / computed; compute tot; tot=w*2+val.sum; endcomp; run;
proc report data=d nowd; column grp w val tot; define grp / group; define w / group; define tot / computed; compute tot; if grp = ' ' then tot = 1; else tot = 0; endcomp; run;

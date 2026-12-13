/* PROC REPORT computed columns (SAS 9.4 runs, invented data).
   - A computed column prints a value only from its own compute block or from a
     block of a column to its RIGHT; otherwise it prints missing, on detail
     rows and on group body rows alike.
   - A report of only analysis and computed columns is ONE summary row and its
     compute blocks run once; a bare analysis column in a block is missing.
   - A DEFINE for a name outside COLUMN only warns. */
data d;
  length grp $4;
  input grp $ val w;
  datalines;
a 1 10
a 2 20
b 3 30
;
run;
proc report data=d nowd; column grp val tot; define tot / computed; compute val; tot=7; endcomp; run;
proc report data=d nowd; column tot val; define tot / computed; compute val; tot=7; endcomp; run;
proc report data=d nowd; column val tot; compute tot; tot=7; endcomp; run;
proc report data=d nowd; column val tot; define tot / computed; compute tot; tot=7; endcomp; run;
proc report data=d nowd; column val w tot; define tot / computed; compute tot; tot=val*2+w; endcomp; run;
proc report data=d nowd; column val w tot; define val / analysis mean; compute tot; tot=val+w; endcomp; run;
proc report data=d nowd; column grp val tot; define tot / computed; compute tot; tot=val*2; endcomp; run;
proc report data=d nowd; column val tot2 tot; define tot2 / computed; define tot / computed; compute tot2; tot2=1; endcomp; compute tot; tot=tot2+val; endcomp; run;
proc report data=d nowd; column grp val tot; define grp / group; define tot / computed; break after grp / summarize; compute after grp; tot=5; endcomp; run;
proc report data=d nowd; column grp val tot; define grp / group; define tot / computed; rbreak after / summarize; compute after; tot=5; endcomp; run;
proc report data=d nowd; column grp val; define grp / group; define zz / 'Z'; run;

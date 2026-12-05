/* FEAT-graph-lifetestsurvival: under ODS GRAPHICS ON the product-limit step
 * draws its default survival plot and exits 0, with and without STRATA, BY
 * and NOPRINT; PLOTS=NONE stops the graph. Invented data.
 */
ods graphics on;
data plotted;
input time status grp $ n @@;
datalines;
0 0 A 1  0 1 A 1  1 0 A 1  2 1 A 1  2 1 A 1  2 0 A 1  2 0 A 1  3 0 A 1
4 1 A 1  5 0 A 1  5 0 A 1  1 1 B 2  3 1 B 3  3 0 B 2  6 1 B 1  8 0 B 4
;
run;
title 'Two groups';
proc lifetest data=plotted;
time time*status(0);
strata grp;
run;
title;
proc lifetest data=plotted noprint;
time time*status(0);
strata grp;
run;
proc lifetest data=plotted notable;
time time*status(0);
by grp;
run;
proc lifetest data=plotted plots=none notable;
time time*status(0);
run;

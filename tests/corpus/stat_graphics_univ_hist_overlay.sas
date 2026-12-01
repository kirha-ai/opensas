/* FEAT-base-stat-graphics: HISTOGRAM OVERLAY, BARFILL= and CONTENTS=
 * (Statistical Procedures pp.330, 399, 405), checked against SAS 9.4M9 (ODS
 * OUTPUT Histogram=, graph dynamics, ODS TRACE and the log).
 *  1. OVERLAY, one CLASS variable: one graph, the two levels overlaid on the
 *     bins of the comparative histogram (BinCount1, BinCount2).
 *  2. OVERLAY, two CLASS variables: one cell per level of the first, the
 *     levels of the second overlaid, each with its own fitted curve.
 *  3. BARFILL=(g): the cells of a level of g share a color (column BarFill).
 *  4. BARFILL=(h) with CLASS g h: four cells, two colors.
 *  5. OVERLAY with BARFILL=: WARNING, BARFILL= ignored. STATREF= lines stand
 *     at the mean of each overlaid level.
 *  6. OVERLAY with HANGING: WARNING, HANGING ignored.
 *  7. Without CLASS neither option changes the histogram.
 *  8. CONTENTS='string' names the table of contents entry only.
 *  9. CONTENTS='' removes the grouping level: ODS path Univariate.x.Histogram.
 * Invented data. */
options nodate nonumber;
ods listing gpath="%sysfunc(pathname(work))";
data d; input g $ h $ x @@; u=_n_; datalines;
a u 4.1 a u 5.3 a u 6.0 a v 5.5 a v 7.2 a v 6.1 a u 4.9 a v 5.8 a u 5.1 a v 6.6
b u 6.4 b u 7.9 b u 8.3 b v 7.1 b v 9.0 b v 8.8 b u 7.5 b v 8.1 b u 6.9 b v 7.7
a u 5.1 b v 8.1
;
ods graphics on;
ods trace on;
proc univariate data=d noprint; class g; var x; histogram x / overlay; run;
proc univariate data=d noprint; class g h; var x; histogram x / overlay normal(noprint); run;
proc univariate data=d noprint; class g; var x; histogram x / barfill=(g); run;
proc univariate data=d noprint; class g h; var x; histogram x / barfill=(h); run;
proc univariate data=d noprint; class g; var x; histogram x / overlay barfill=(g) statref=mean; run;
proc univariate data=d noprint; class g; var x; histogram x / overlay normal(noprint) hanging; run;
proc univariate data=d noprint; var x; histogram x / overlay barfill=(g); run;
proc univariate data=d noprint; var x; histogram x / contents='My group'; run;
proc univariate data=d noprint; var x; histogram x / contents=''; run;
ods trace off;
ods graphics off;

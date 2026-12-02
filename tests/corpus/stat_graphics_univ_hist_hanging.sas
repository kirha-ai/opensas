/* FEAT-base-stat-graphics: HISTOGRAM HANGING and CLIPCURVES (Statistical
 * Procedures pp.331, 334, Figure 4.7). A hanging histogram draws each bar as
 * a line at the bin midpoint, from the one fitted curve down by the bar
 * height; the two ends are the columns HangYorigin and HangY that SAS 9.4M9
 * writes with ODS OUTPUT Histogram=.
 *  1. Percent scale.            2. VSCALE=COUNT.
 *  3. With CLASS each cell hangs from its own curve; a bin without
 *     observations hangs a line of no length, which is not drawn.
 *  4. No fitted curve: WARNING, ordinary bars.
 *  5. Two fitted curves: WARNING, ordinary bars.
 *  6. CLIPCURVES scales the axis by the bars alone: the tallest bar is 31.8
 *     percent and the axis ends at 35 (SAS dynamic _YMAX=35), although the
 *     curve peaks near 240.
 *  7. The same curve without CLIPCURVES stretches the axis.
 * Invented data. */
options nodate nonumber;
ods listing gpath="%sysfunc(pathname(work))";
data d; input g $ h $ x @@; u=_n_; datalines;
a u 4.1 a u 5.3 a u 6.0 a v 5.5 a v 7.2 a v 6.1 a u 4.9 a v 5.8 a u 5.1 a v 6.6
b u 6.4 b u 7.9 b u 8.3 b v 7.1 b v 9.0 b v 8.8 b u 7.5 b v 8.1 b u 6.9 b v 7.7
a u 5.1 b v 8.1
;
ods graphics on;
proc univariate data=d noprint; var x; histogram x / normal hanging; run;
proc univariate data=d noprint; var x; histogram x / hang normal vscale=count; run;
proc univariate data=d noprint; class g; var x; histogram x / normal hanging; run;
proc univariate data=d noprint; var x; histogram x / hanging; run;
proc univariate data=d noprint; var x; histogram x / normal lognormal hanging; run;
proc univariate data=d noprint; var x; histogram x / normal(mu=6 sigma=0.2 noprint) clipcurves; run;
proc univariate data=d noprint; var x; histogram x / normal(mu=6 sigma=0.2 noprint); run;
ods graphics off;

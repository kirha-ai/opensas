/* FEAT-base-stat-graphics: HISTOGRAM STATREF= with STATREFLABELS= and
 * STATREFSUBCHAR=, HREFLABPOS= and VREFLABPOS= (Statistical Procedures
 * pp.401-407). The reference values, the labels and the label positions are
 * those of SAS 9.4M9 (ODS OUTPUT Histogram= columns HRefValue and HRefLabel;
 * graph dynamics _HREFLABPOS and _VREFLABPOS).
 *  1. Every keyword; "P 90" is the 90th percentile and "2 STD" the mean plus
 *     two standard deviations; the mode is the smallest most frequent value.
 *  2. A label shows its statistic, written BEST8. in eight columns, in place
 *     of the first STATREFSUBCHAR= character.
 *  3. With CLASS each cell has the statistics of its own observations.
 *  4. A FREQ variable weights the statistics.
 *  5. HREFLABPOS=3 moves the labels to the bottom, VREFLABPOS=2 to the right.
 *  6. A label count that differs from the statistic count: two WARNINGs and
 *     no reference line.
 *  7. A sample without a repeated value has no mode, so no line.
 * Invented data. */
options nodate nonumber;
ods listing gpath="%sysfunc(pathname(work))";
data d; input g $ h $ x @@; u=_n_; datalines;
a u 4.1 a u 5.3 a u 6.0 a v 5.5 a v 7.2 a v 6.1 a u 4.9 a v 5.8 a u 5.1 a v 6.6
b u 6.4 b u 7.9 b u 8.3 b v 7.1 b v 9.0 b v 8.8 b u 7.5 b v 8.1 b u 6.9 b v 7.7
a u 5.1 b v 8.1
;
ods graphics on;
proc univariate data=d noprint; var x; histogram x / statref=mean median q1 q3 p 90 2 std -1 std mode max min; run;
proc univariate data=d noprint; var x; histogram x / href=5 statref=mean p 90 max statreflabels='m #' 'p90=#' 'big #' statrefsubchar='#'; run;
proc univariate data=d noprint; class g; var x; histogram x / statref=mean q2; run;
proc univariate data=d noprint; freq u; var x; histogram x / statref=mean median mode; run;
proc univariate data=d noprint; var x; histogram x / href=5 7 hreflabels='lo' 'hi' hreflabpos=3 vref=10 20 vreflabels='ten' 'twenty' vreflabpos=2; run;
proc univariate data=d noprint; var x; histogram x / statref=mean statreflabels='a' 'b'; run;
proc univariate data=d noprint; var u; histogram u / statref=mode; run;
ods graphics off;

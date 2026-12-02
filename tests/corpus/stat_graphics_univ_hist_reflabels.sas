/* FEAT-base-stat-graphics: HISTOGRAM reference line labels and INSET with
 * OVERLAY, as SAS 9.4M9 does them (ODS OUTPUT Histogram= column HRefLabel and
 * the SAS log of the same steps):
 *  1. STATREF= without STATREFLABELS= beside HREFLABELS=: every STATREF=
 *     line takes the last HREFLABELS= label ('lo' three times).
 *  2. Same with two HREF= lines: 'lo', then 'hi' for the second line and
 *     the three statistics.
 *  3. With CLASS each cell repeats the label on its own statistic.
 *  4. A label count that differs from the line count: two WARNINGs for
 *     VREF=, two for HREF=, two for STATREF=, in that order, and none of
 *     those lines is drawn.
 *  5. INSET with OVERLAY: "WARNING: INSET statements are ignored when the
 *     OVERLAY option is specified." and no inset.
 * Invented data. */
options nodate nonumber;
ods listing gpath="%sysfunc(pathname(work))";
data d; input g $ h $ x @@; datalines;
a u 4.1 a u 5.3 a u 6.0 a v 5.5 a v 7.2 a v 6.1 a u 4.9 a v 5.8 a u 5.1 a v 6.6
b u 6.4 b u 7.9 b u 8.3 b v 7.1 b v 9.0 b v 8.8 b u 7.5 b v 8.1 b u 6.9 b v 7.7
a u 5.1 b v 8.1
;
ods graphics on;
proc univariate data=d noprint; var x; histogram x / href=5 statref=mean q2 hreflabels='lo'; run;
proc univariate data=d noprint; var x; histogram x / href=5 7 hreflabels='lo' 'hi' statref=mean max min; run;
proc univariate data=d noprint; class g; var x; histogram x / href=5 hreflabels='lo' statref=mean; run;
proc univariate data=d noprint; var x; histogram x / vref=10 20 vreflabels='a' href=5 hreflabels='p' 'q' statref=mean statreflabels='m' 'n'; run;
proc univariate data=d noprint; class g; var x; histogram x / overlay; inset n mean; run;

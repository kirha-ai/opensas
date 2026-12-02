/* FEAT-base-stat-graphics: ODS identity and paneling of PROC FREQ frequency
 * plots (Statistical Procedures pp.130, 137). The 77 ODS TRACE records below
 * (name, label, template, path, in order) are those of SAS 9.4M9 for the
 * same steps on a 3 x 6 table:
 *  - the template is named by the layout (OneWay, Stacked for
 *    TWOWAY=STACKED and CLUSTER, VGroup, HGroup), the scale (Freq, Percent)
 *    and the type (Chart, DotPlot); ORIENT= does not change it;
 *  - a two-way plot shows at most four sections per panel, NPANELPOS=n at
 *    most |n| (balanced for n > 0, one panel for 0); the sections are the
 *    levels of the GROUPBY= variable, except in the vertical bar chart of
 *    the GROUPVERTICAL layout, where they are those of the other variable;
 *  - a plot of several panels is FreqPlotPanel "Panel n" under
 *    Freq.Table1.FreqPlot.FreqPlotPanel.
 * Invented counts. */
options nodate nonumber;
ods listing gpath="%sysfunc(pathname(work))";
data t; do r=1 to 3; do c=1 to 6; n=1+mod(r*c+r,5); output; end; end; run;
ods graphics on;

ods trace on;
%macro f2(i, opts);
title "F&i &opts";
proc freq data=t; weight n; tables r*c / plots(only)=freqplot(&opts); run;
%mend;
%f2(1, %str())
%f2(2, %str(twoway=grouphorizontal))
%f2(3, %str(twoway=stacked))
%f2(4, %str(twoway=cluster))
%f2(5, %str(orient=horizontal))
%f2(6, %str(orient=horizontal twoway=grouphorizontal))
%f2(7, %str(orient=horizontal twoway=stacked))
%f2(8, %str(orient=horizontal twoway=cluster))
%f2(9, %str(type=dotplot))
%f2(10, %str(type=dotplot twoway=grouphorizontal))
%f2(11, %str(type=dotplot twoway=stacked))
%f2(12, %str(type=dotplot orient=vertical))
%f2(13, %str(scale=percent))
%f2(14, %str(scale=grouppercent))
%f2(15, %str(scale=percent twoway=stacked))
%f2(16, %str(scale=percent type=dotplot))
%f2(17, %str(scale=percent orient=horizontal))
%f2(18, %str(groupby=row))
%f2(19, %str(scale=grouppercent twoway=cluster))
%f2(20, %str(scale=grouppercent orient=horizontal))
%f2(21, %str(npanelpos=2))
%f2(22, %str(npanelpos=3))
%f2(23, %str(npanelpos=-4))
%f2(24, %str(npanelpos=5))
%f2(25, %str(npanelpos=0))
%f2(26, %str(npanelpos=-2 groupby=row))
%f2(27, %str(npanelpos=6))
%f2(28, %str(npanelpos=4))
%f2(29, %str(npanelpos=2 twoway=stacked))
%f2(30, %str(npanelpos=4 twoway=grouphorizontal))
%f2(31, %str(groupby=row twoway=grouphorizontal))
%f2(32, %str(groupby=row orient=horizontal))
%f2(33, %str(groupby=row orient=horizontal twoway=grouphorizontal))
%f2(34, %str(groupby=row type=dotplot))
%f2(35, %str(groupby=row type=dotplot twoway=grouphorizontal))
%f2(36, %str(groupby=row type=dotplot orient=vertical))
%f2(37, %str(groupby=row type=dotplot orient=vertical twoway=grouphorizontal))
%f2(38, %str(type=dotplot orient=vertical twoway=grouphorizontal))
%f2(39, %str(groupby=row))
%f2(40, %str(orient=horizontal twoway=grouphorizontal))
%macro o1(i, opts);
title "O&i &opts";
proc freq data=t; weight n; tables c / chisq plots(only)=(freqplot(&opts) cumfreqplot(&opts) deviationplot(&opts)); run;
%mend;
%o1(1, %str())
%o1(2, %str(orient=horizontal))
%o1(3, %str(type=dotplot))
%o1(4, %str(type=dotplot orient=vertical))
%macro o2(i, opts);
title "O&i &opts";
proc freq data=t; weight n; tables c / plots(only)=(freqplot(&opts) cumfreqplot(&opts)); run;
%mend;
%o2(5, %str(scale=percent))
%o2(6, %str(scale=percent orient=horizontal))
%o2(7, %str(scale=percent type=dotplot))
%o2(8, %str(scale=percent type=dotplot orient=vertical))

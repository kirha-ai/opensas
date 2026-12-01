/* FEAT-base-stat-graphics: plot-options of PROC FREQ RELRISKPLOT and
 * ODDSRATIOPLOT (Statistical Procedures Table 3.17, pp.135-139): CL=,
 * RANGE=, CLDISPLAY= and NPANELPOS=. Invented 5 x 2 x 2 table. The plotted
 * statistics and limits, the display range (SAS dynamics _ORMIN/_ORMAX), the
 * panel contents and the titles are those of SAS 9.4M9 for each step
 * (ODS OUTPUT RelRiskPlot= rows and the graph dynamics):
 *   CL=SCORE | LR | WALDMODIFIED plot the unmodified ratio with that limit
 *     type and no common ratio;
 *   RANGE=(min,max) sets the bounds given, RANGE=CLIP the range of the
 *     statistics;
 *   NPANELPOS=2 gives panels of strata 1-2, 3-4 and 5, each with the common
 *     ratio; NPANELPOS=4 balances 5 strata as 3 + 2;
 *   CLDISPLAY=SERIFARROW marks each limit cut by RANGE= with an arrowhead. */
options nodate nonumber;
ods listing gpath="%sysfunc(pathname(work))";
data t; input s r c n @@; datalines;
1 1 1 3 1 1 2 1 1 2 1 1 1 2 2 3
2 1 1 2 2 1 2 1 2 2 1 1 2 2 2 2
3 1 1 5 3 1 2 2 3 2 1 1 3 2 2 6
4 1 1 4 4 1 2 4 4 2 1 3 4 2 2 3
5 1 1 9 5 1 2 1 5 2 1 2 5 2 2 8
;
ods graphics on;
proc freq data=t; tables s*r*c / relrisk plots(only)=relriskplot(cl=score) cmh noprint; weight n; run;
proc freq data=t; tables s*r*c / relrisk plots(only)=relriskplot(cl=lr) cmh noprint; weight n; run;
proc freq data=t; tables s*r*c / relrisk plots(only)=relriskplot(cl=waldmodified) cmh noprint; weight n; run;
proc freq data=t; tables s*r*c / relrisk plots(only)=relriskplot(column=2 cl=score) cmh noprint; weight n; run;
proc freq data=t; tables s*r*c / relrisk plots(only)=relriskplot(range=(0.5,4) cldisplay=serifarrow) cmh noprint; weight n; run;
proc freq data=t; tables s*r*c / relrisk plots(only)=relriskplot(range=clip) cmh noprint; weight n; run;
proc freq data=t; tables s*r*c / relrisk plots(only)=relriskplot(range=(,3) cldisplay=line) cmh noprint; weight n; run;
proc freq data=t; tables s*r*c / relrisk plots(only)=relriskplot(npanelpos=2) cmh noprint; weight n; run;
proc freq data=t; tables s*r*c / relrisk plots(only)=relriskplot(npanelpos=4 order=descending cldisplay=bar 0.5) cmh noprint; weight n; run;
proc freq data=t; tables s*r*c / relrisk plots(only)=oddsratioplot(cl=score logbase=2 range=(0.25,64)) cmh noprint; weight n; run;
ods graphics off;

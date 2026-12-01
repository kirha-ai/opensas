/* FEAT-base-stat-graphics: PLOTS with ODS Graphics draws one "Distribution
 * and Probability Plot" per BY group and analysis variable, then side-by-side
 * box plots of the BY groups (Statistical Procedures Example 4.5, pp.477-481;
 * AirPoll is the manual's published sample). Object names, labels, templates
 * and paths are the SAS 9.4M9 ODS TRACE records; the bin counts, box plot
 * statistics and normal quantiles are the SAS 9.4M9 ODS OUTPUT Plots= rows
 * for the same data; the default titles are those of the SAS graph templates
 * and the reference line is the template's _REFINT/_REFSLOPE (mean, standard
 * deviation). NOBYPLOT drops the side-by-side plot, NOPRINT every plot,
 * ODSTITLE= replaces the default title, and only SSPLOT(...) options reach
 * the side-by-side plot (SAS 9.4M9 graph dynamics). */
options nodate nonumber;
ods listing gpath="%sysfunc(pathname(work))";
data AirPoll (keep = Site Ozone);
  label Site = 'Site Number' Ozone = 'Ozone level (in ppb)';
  do i = 1 to 3;
    input Site @@;
    do j = 1 to 15; input Ozone @@; output; end;
  end;
  datalines;
102 4 6 3 4 7 8 2 3 4 1 3 8 9 5 6
134 5 3 6 2 1 2 4 3 2 4 6 4 6 3 1
137 8 9 7 8 6 7 6 7 9 8 9 8 7 8 5
;
ods graphics on;
ods trace on;
ods select Plots SSPlots;
proc univariate data=AirPoll plot; by Site; var Ozone; run;
ods trace off;
ods select Plots SSPlots;
proc univariate data=AirPoll plots(odstitle='Ozone at \n') nobyplot; by Site; var Ozone; run;
ods select Plots SSPlots;
proc univariate data=AirPoll plots(odstitle='Main' ssplot(odstitle='Sites side by side' odsfootnote='SS note')); by Site; var Ozone; run;
proc univariate data=AirPoll plots noprint; var Ozone; run;
ods graphics off;

/* expect-rc: 2
 * FEAT-base-stat-graphics: the line printer side-by-side box plots that PLOTS
 * prints after the last BY group are fitted to the page. Here SAS 9.4M9 fills
 * the 24-line page with the plot and starts a new page for its axis; opensas
 * does not paginate procedure output, so the step stops with an error
 * instead of printing a plot SAS would lay out differently. A longer page,
 * NOBYPLOT or ODS Graphics is the supported route. */
options nodate nonumber linesize=96 pagesize=24;
ods graphics off;
data airpoll; do i=1 to 3; input Site @@; do j=1 to 15; input Ozone @@; output; end; end; drop i j; datalines;
102 4 6 3 4 7 8 2 3 4 1 3 8 9 5 6
134 5 3 6 2 1 2 4 3 2 4 6 4 6 3 1
137 8 9 7 8 6 7 6 7 9 8 9 8 7 8 5
;
ods select SSPlots;
proc univariate data=airpoll plots; by site; var ozone; run;

/* FEAT-base-stat-graphics: PROC UNIVARIATE PLOTS with BY and no ODS Graphics
 * prints side-by-side box plots ("Schematic Plots") after the last BY group
 * (Statistical Procedures p.422, Example 4.5). The vertical axis is fitted to
 * the lines left on the page, so PAGESIZE, the TITLE and FOOTNOTE lines and
 * the number of BY variables all change it. Every plot below is identical to
 * the SAS 9.4M9 listing of the same step. AirPoll is the manual's sample;
 * the other values are invented. */
options nodate nonumber linesize=96 pagesize=60;
ods graphics off;
data airpoll; do i=1 to 3; input Site @@; do j=1 to 15; input Ozone @@; output; end; end; drop i j; datalines;
102 4 6 3 4 7 8 2 3 4 1 3 8 9 5 6
134 5 3 6 2 1 2 4 3 2 4 6 4 6 3 1
137 8 9 7 8 6 7 6 7 9 8 9 8 7 8 5
;
data named; set airpoll; length nm $8 lg $12; nm=cats('s',site); lg=cats('site',site,'abcde'); label ozone='Ozone level'; format site z5.; run;
data scales; do g=1 to 2; do i=1 to 12;
  y3=-12+mod(i*11+g,35); y6=1e6*mod(i*7+g,13); y8=1000+mod(i*3+g,7)/100;
  output; end; end; drop i; run;
data wide; do g=1 to 6; do i=1 to 12; x=mod(i*37+g*11,101)/3+g; if mod(i*g,13)=5 then x=x*4; output; end; end; drop i; run;
title 'Three sites';
ods select SSPlots; proc univariate data=airpoll plots; by site; var ozone; run;
options pagesize=46;
ods select SSPlots; proc univariate data=airpoll plot; by site; var ozone; run;
options pagesize=33;
ods select SSPlots; proc univariate data=airpoll plots; by site; var ozone; run;
options pagesize=47;
title2 'Second title line'; footnote 'A footnote';
ods select SSPlots; proc univariate data=named plots; by nm site; var ozone; run;
title2; footnote;
title 'Long BY value';
ods select SSPlots; proc univariate data=named plots; by lg; var ozone; run;
title 'Several variables and scales';
options pagesize=44;
ods select SSPlots; proc univariate data=scales plots; by g; var y3 y6 y8; run;
title 'Six groups with outliers';
options pagesize=43;
ods select SSPlots; proc univariate data=wide plots; by g; var x; run;
title;

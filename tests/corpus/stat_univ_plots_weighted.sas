/* FEAT-base-stat-graphics: PROC UNIVARIATE PLOTS with a WEIGHT statement and
 * no ODS Graphics prints a weighted bar chart, a box plot of the weighted
 * quantiles and a weighted normal probability plot (Statistical Procedures
 * pp.421-422). The plot lines of every panel below are identical to the SAS
 * 9.4M9 listing of the same step (invented data):
 *  - a star stands for the smallest unit that draws the largest row in 45
 *    stars (0.2, 0.1, 50 and 3 below); the weighted count is written BEST8.
 *    and a row without positive weight shows none;
 *  - the box plot stands two columns right of the wider of the rows and the
 *    line that explains the star;
 *  - the reference line of the probability plot has slope std / sqrt(average
 *    weight) for VARDEF=DF and N and slope std for WDF and WEIGHT; tied
 *    values are one point; a value of weight zero is plotted;
 *  - FREQ multiplies the weights; CLASS and BY panels and the side-by-side
 *    schematic plots use the weighted statistics;
 *  - with LINESIZE=132 the plots sit side by side;
 *  - a 25-line page shortens the plot to 13 rows.
 * SAS also starts a new page between stacked plots; opensas does not paginate
 * procedure output. */
options nodate nonumber linesize=100 pagesize=60;
ods graphics off;
data w; input x w1 w2 @@; g=1+(x>14); f=1+mod(_n_,3);
 w900=w1*100; w12=w1*12; wz=w1; if x=9 then wz=0; if x=21 then wz=-1; if x=30 then wz=.;
datalines;
3 1 0.5  5 2 1.5  6 1 2.25  7 3 0.75  8 1 1  9 2 3.5  10 1 0.25  11 2 1  12 3 2  14 1 0.5
15 2 1.25  17 1 4  18 1 0.5  21 2 1  22 1 2  25 3 0.75  26 1 1.5  30 1 1  31 2 0.5  38 1 2
;
data c; input x w @@; datalines;
1 0.1 1.2 0.1 1.4 0.1  6 0.1 6.1 0.1 6.2 0.1 6.3 0.1 6.4 0.1 6.5 0.1 6.6 0.1
11 1 11.5 2  16 0 16.5 0  30 0.3 31 0.6
;
data e; input x w @@; datalines;
1 1 2 5 2 1 2 0.5 3 2 4 1 4 3 5 1 6 2 7 1
;
title 'weighted plots';
ods select plots; proc univariate data=w plots; var x; weight w1; run;
ods select plots; proc univariate data=w plots; var x; weight w2; run;
ods select plots; proc univariate data=w plots vardef=wdf; var x; weight w2; run;
ods select plots; proc univariate data=w plots vardef=n; var x; weight w2; run;
ods select plots; proc univariate data=w plots; var x; weight wz; run;
ods select plots; proc univariate data=w plots; var x; weight w900; run;
ods select plots; proc univariate data=w plots; var x; weight w12; run;
ods select plots; proc univariate data=c plots; var x; weight w; run;
ods select plots; proc univariate data=e plots; var x; weight w; run;
ods select plots; proc univariate data=w plots; var x; weight w2; freq f; run;
ods select plots; proc univariate data=w plots; class g; var x; weight w1; run;
ods select plots ssplots; proc univariate data=w plots; by g; var x; weight w2; run;
options linesize=132;
ods select plots; proc univariate data=w plots; var x; weight w1; run;
ods select plots; proc univariate data=w plots; var x; weight w900; run;
options linesize=100 pagesize=25;
data m; do i=1 to 300; x=mod(i*37,101)/4; w=1+mod(i,7)/4; output; end; run;
ods select plots; proc univariate data=m plots; var x; weight w; run;

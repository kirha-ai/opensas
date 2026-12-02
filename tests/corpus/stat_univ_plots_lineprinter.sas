/* FEAT-base-stat-graphics: PROC UNIVARIATE PLOTS without ODS Graphics prints
 * the legacy line printer panel (Statistical Procedures pp.303, 422): a
 * stem-and-leaf plot or horizontal bar chart, a box plot and a normal
 * probability plot. Every panel below is byte-identical to the SAS 9.4M9
 * listing of the same step (invented data): side-by-side and stacked layouts,
 * "Multiply Stem.Leaf", half-stem and two-stem rows, negative stems, '0' and
 * '*' outliers (a row holding both shows '0'), a mean above the upper whisker, the bar chart for a row of
 * more than 48 values, PLOTSIZE=, FREQ, CLASS and BY with NOBYPLOT. A constant
 * sample prints no panel. */
options nodate nonumber linesize=120 pagesize=60;
ods graphics off;
data eight; do x=1 to 8; output; end; run;
data decimals; input x @@; datalines;
0.12 0.23 0.31 0.48 0.52 0.76 0.87 1.03 1.29 1.36 1.70 2.28 2.74 3.52 4.85 6.21
;
data signed; input x @@; datalines;
-12 -7 -3 0 2 5 8 15 22
;
data strength; input x @@; datalines;
1243.51 1221.95 1131.67 1129.70 1198.08 1273.31 1250.24 1225.47 1126.78 1174.62
1250.79 1216.75 1285.30 1214.14 1270.24 1249.55 1166.02 1278.85 1280.74 1201.96
1101.73 1165.79 1186.19 1124.46 1213.62 1213.93 1289.59 1208.27 1247.48 1284.34
1209.09 1146.78 1224.03 1200.43 1183.42 1195.66 1258.31 1136.05 1177.44 1246.13
1183.67 1206.50 1195.69 1223.49 1147.47 1171.76 1207.28 1131.33 1215.92 1202.17
;
data tails; input x @@; datalines;
-90 -91 -30 10 10 10 11 11 11 12 12 30 31 90 91
;
data mixed; input x @@; datalines;
-51 -49 -30 10 10 10 11 11 11 12 12 30 31 59 61
;
data pulled; do x=1 to 45; output; end; do i=1 to 10; x=400; output; end; drop i; run;
data bars; do j=1 to 100; x=round((j-1)*2/99); output; end; drop j; run;
data flat; do i=1 to 6; x=5; output; end; run;
data groups; input g x f @@; datalines;
0 2 1 0 5 1 0 5 2 0 9 1 1 8 1 1 13 2 1 12 1 1 17 1
;
ods select Plots; proc univariate data=eight plots; var x; run;
options linesize=96;
ods select Plots; proc univariate data=eight plot; var x; run;
options linesize=120;
ods select Plots; proc univariate data=decimals plots; var x; run;
ods select Plots; proc univariate data=signed plots; var x; run;
ods select Plots; proc univariate data=strength plots; var x; run;
ods select Plots; proc univariate data=strength plots plotsize=8; var x; run;
ods select Plots; proc univariate data=strength plots plotsize=20; var x; run;
ods select Plots; proc univariate data=tails plots; var x; run;
ods select Plots; proc univariate data=mixed plots; var x; run;
ods select Plots; proc univariate data=pulled plots; var x; run;
ods select Plots; proc univariate data=bars plots; var x; run;
ods select Plots; proc univariate data=flat plots; var x; run;
ods select Plots; proc univariate data=groups plots; var x; freq f; run;
ods select Plots; proc univariate data=groups plots; class g; var x; run;
ods select Plots; proc univariate data=groups plots nobyplot; by g; var x; run;

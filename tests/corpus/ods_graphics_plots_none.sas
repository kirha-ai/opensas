/* expect-rc: 0
 * GAP-defaultgraphaudit (D-035): under ODS GRAPHICS ON a step whose default
 * graph is switched off has no missing graph, so no warning and exit 0.
 * SAS 9.4 ODS TRACE runs: PLOTS=NONE (PLOT=NONE) in SURVEYMEANS and LOESS
 * and `ods exclude FitPlot;` before SURVEYREG draw no graph and print the
 * same tables. Invented data.
 */
options nodate nonumber nocenter;
title;
ods graphics on;
data d;
do i = 1 to 30;
g = mod(i, 3) + 1;
x = mod(i*7, 13) + i/10;
y = 2 + 0.5*x + mod(i*3, 7)/3 + g;
output;
end;
run;
proc surveymeans data=d plot=none;
var y;
run;
proc loess data=d plots=none;
model y=x / smooth=0.5;
run;
ods exclude FitPlot;
proc surveyreg data=d;
model y=x;
run;

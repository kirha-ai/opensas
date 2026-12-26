/* expect-rc: 1
 * GAP-defaultgraphaudit (D-035): a step that stops for a user error draws no
 * graph in SAS, so it reports no missing default graph: the run exits 1 (fix
 * the program), not 2, and the log has no graph warning. Invented data.
 */
options nodate nonumber nocenter;
title;
ods graphics on;
data d;
do i = 1 to 12;
x = mod(i*7, 13) + i/10;
y = 2 + 0.5*x + mod(i*3, 7)/3;
output;
end;
run;
proc tpspline data=d;
model y=(x) / range=(3,1);
run;

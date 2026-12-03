/* expect-rc: 2
 * D-035: a default ODS graph that is not drawn warns and exits 2; the REG
 * tables still print and the later step still runs. Invented data.
 */
options nodate nonumber nocenter;
ods graphics on;
data d; input x y @@; datalines;
1 2 2 3 3 5 4 4
; run;
proc reg data=d; model y=x; run; quit;
proc print data=d(obs=2); run;

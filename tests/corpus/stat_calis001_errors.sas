/* expect-rc: 1
 * STAT-CALIS-001: documented user errors. The same variable as FREQ and
 * WEIGHT (SAS: "Variable f cannot serve as a WEIGHT and a FREQ variable at
 * the same time." - reference run), an unknown variable and a character
 * model variable (rc 1; those two message texts are not SAS-verified).
 * Invented data.
 */
options nosyntaxcheck nodate nonumber nocenter linesize=160 pagesize=max;
data s;
 input y x z f c $;
 datalines;
4 1 1 1 a
6 2 1 1 b
7 3 2 2 a
9 4 1 1 b
13 5 3 1 a
12 6 2 1 b
;
proc calis data=s; path y <=== x z; freq f; weight f; run;
proc calis data=s; path y <=== x nosuch; run;
proc calis data=s; path y <=== x c; run;

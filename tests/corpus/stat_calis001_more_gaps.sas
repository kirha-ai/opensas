/* expect-rc: 2
 * STAT-CALIS-001: requests whose SAS 9.4 listing (reference run
 * 2026-11-29) needs machinery outside this ticket must fail visibly and
 * print nothing: values of 1E-3 scale (SAS iterates with GCONV2 and uses
 * a Moore-Penrose inverse, STAT-CALIS-017/-025), an error variance below
 * 0.01 (SAS starts it at 0.01 and iterates, STAT-CALIS-017), a CORR
 * analysis with 7 variables (residual distribution page, STAT-CALIS-026),
 * TYPE=EST input (SAS: "COV matrix not found", "One or more elements of
 * the parameter vector ... is missing", or with PARMS and COV rows an
 * analysis with N 10000 and no WARNING; not generalised), path
 * coefficients of 5E-4 and 5E-5 (SAS starts them at 0.001 and iterates,
 * STAT-CALIS-017/-020), a variance ratio of 1E7 (SAS: Moore-Penrose
 * inverse, STAT-CALIS-025/-033).
 * Invented data.
 */
options nosyntaxcheck nodate nonumber nocenter linesize=160 pagesize=max;
data s;
 input y x z f w g;
 datalines;
4 1 1 1 1 1
6 2 1 1 2 1
7 3 2 2 1 1
9 4 1 1 1 1
13 5 3 1 2 1
12 6 2 3 1 1
17 7 4 1 1 2
19 8 3 2 2 2
20 9 5 1 1 2
23 10 3 1 1 2
25 11 5 1 2 2
24 12 4 1 1 2
;
data sm; set s; x = x*1000; z = z*1000; run;
proc calis data=sm; path y <=== x z; run;
data se; set s; y = 2*x + mod(_n_,3)*0.1 - 0.1; run;
proc calis data=se; path y <=== x; run;
data wr; set s; a1=y; a2=x; a3=z; a4=w; a5=x*x; a6=z*w; a7=f+x/3; run;
proc calis data=wr corr; path a1 <=== a2 a3 a4 a5 a6 a7; run;
data es(type=est);
 input _type_ $ _name_ $ y x;
 datalines;
PARMS . 1 2
;
proc calis data=es; path y <=== x; run;
data sm1; set s; y = 3*w + 0.0005*x; run;
proc calis data=sm1; path y <=== x; run;
data sm2; set s; y = 3*w + 0.00005*x; run;
proc calis data=sm2; path y <=== x; run;
data ns; set s; y = 5000*w - 0.5*x; run;
proc calis data=ns; path y <=== x; run;
data es2(type=est);
 input _type_ $ _name_ $ y x;
 datalines;
PARMS . 1 2
COV y 60 25
COV x 25 13
;
proc calis data=es2; path y <=== x; run;

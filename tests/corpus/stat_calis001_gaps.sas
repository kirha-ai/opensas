/* expect-rc: 2
 * STAT-CALIS-001: valid PROC CALIS requests outside the verified slice must
 * fail visibly (D-009 gap) and print nothing: a t value too wide for the
 * verified field, a non-saturated model (extra VAR variable), another
 * arrow form, PROC statement options, other model statements, FREQ with
 * WEIGHT, a fractional FREQ value, several PATH entries, a model without
 * PATH. Invented data.
 */
options nosyntaxcheck nodate nonumber nocenter linesize=160 pagesize=max;
data s;
 input y x z f w;
 datalines;
4 1 1 1 1
6 2 1 1 2
7 3 2 2 1
9 4 1 1 1
13 5 3 1 2
12 6 2 1.5 1
17 7 4 1 1
19 8 3 2 2
20 9 5 1 1
23 10 3 1 1
25 11 5 1 2
24 12 4 1 1
;
proc calis data=s; path y <=== x; run;
proc calis data=s; var x z y f; path y <=== x z; run;
proc calis data=s; path y <--- x z; run;
proc calis data=s method=uls; path y <=== x z; run;
proc calis data=s; lineqs y = b1 x + e1; run;
proc calis data=s; path y <=== x z; freq f; weight w; run;
proc calis data=s; path y <=== x z; freq f; run;
proc calis data=s; path y <=== x, y <=== z; run;
proc calis data=s; var x z y; run;

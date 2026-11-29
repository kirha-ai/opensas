/* expect-rc: 2
 * STAT-CALIS-001: valid PROC CALIS requests outside the verified slice must
 * fail visibly (D-009 gap) and print nothing: a nearly exact linear
 * dependence (|t| of 1E5 or more; SAS's singularity criterion is not
 * verified between the probed points), a non-saturated model (extra VAR
 * variable), another arrow form, PROC statement options (METHOD=ULS,
 * METHOD=FIML missing-pattern analysis: STAT-CALIS-014), other model
 * statements, several PATH entries, a model without PATH. Invented data.
 * The TYPE=UCOV case without MEAN is a SAS ERROR (reference run
 * 2026-11-29, rc 1). (FREQ with WEIGHT and a fractional FREQ moved to
 * stat_calis001_input, verified against SAS, 2026-11-29.)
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
data tight;
 input y x @@;
 datalines;
2.02 1 3.98 2 6.01 3 7.99 4 10 5 12.03 6 13.97 7 16.005 8 17.995 9 20.015 10 21.985 11 24 12
;
proc calis data=tight; path y <=== x; run;
proc calis data=s; var x z y f; path y <=== x z; run;
proc calis data=s; path y <--- x z; run;
proc calis data=s method=uls; path y <=== x z; run;
proc calis data=s; lineqs y = b1 x + e1; run;
proc calis data=s method=fiml; path y <=== x z; run;
data u(type=ucov);
 input _type_ $ _name_ $ y x;
 datalines;
N    .  12 12
UCOV y  60 25
UCOV x  25 13
;
proc calis data=u; path y <=== x; run;
proc calis data=s; path y <=== x, y <=== z; run;
proc calis data=s; var x z y; run;

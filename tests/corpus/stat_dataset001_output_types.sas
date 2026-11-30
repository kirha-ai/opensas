/* STAT-DATASET-001: S154 Table A.2 output data set types. PROC REG OUTEST=
 * is TYPE=EST and PROC MI EM OUTEM= is TYPE=COV (alongside the existing
 * PROC CORR OUTP= TYPE=CORR); ATTRC(dsid,'TYPE') and PROC CONTENTS OUT=
 * TYPEMEM report it. Data: REG on invented data; MI on the Fitness1 sample
 * published in the SAS/STAT 15.4 guide, chapter 82.
 */
data raw; input x y @@; datalines;
1 2 2 3 3 5 4 4 5 7 6 6
;
proc reg data=raw outest=est noprint; model y=x; run; quit;
data Fitness1;
input Oxygen RunTime RunPulse @@;
datalines;
44.609 11.37 178 45.313 10.07 185
54.297 8.65 156 59.571 . .
49.874 9.22 . 44.811 11.63 176
. 11.95 176 . 10.85 .
39.442 13.08 174 60.055 8.63 170
50.541 . . 37.388 14.03 186
44.754 11.12 176 47.273 . .
51.855 10.33 166 49.156 8.95 180
40.836 10.95 168 46.672 10.00 .
46.774 10.25 . 50.388 10.08 168
39.407 12.63 174 46.080 11.17 156
45.441 9.63 164 . 8.92 .
45.118 11.08 . 39.203 12.88 168
45.790 10.47 186 50.545 9.93 148
48.673 9.40 186 47.920 11.50 170
47.467 10.50 170
;
run;
ods listing close;
proc mi data=Fitness1 seed=1518971 nimpute=0;
em outem=outem;
var Oxygen RunTime RunPulse;
run;
ods listing;
proc contents data=outem out=co(keep=typemem) noprint; run;
data _null_;
  file print;
  d = open('est'); t1 = attrc(d, 'TYPE'); rc = close(d);
  d = open('outem'); t2 = attrc(d, 'TYPE'); rc = close(d);
  set co(obs=1);
  put 'REG OUTEST= ' t1 / 'MI OUTEM= ' t2 / 'CONTENTS OUT= TYPEMEM ' typemem;
  stop;
run;

/* STAT-CORRPRINT-001: SAS 9.4 PROC CORR listing with labels, names longer
   than 8, combined options, two BY variables, Spearman, Kendall and
   Hoeffding. Invented data; expected = SAS 9.4 run of this exact program. */
options nodate nonumber nocenter;
data d; input x y z g $ h; label x='Height in cm' y='Weight';
datalines;
1 2 4 A 1
2 5 3 A 1
3 5 6 A 2
4 9 5 B 1
5 8 7 B 2
6 13 9 B 2
7 12 8 B 1
8 17 10 A 2
9 15 12 A 1
10 21 11 B 2
11 20 14 A 2
12 26 13 B 1
;
proc corr data=d; var x y z; run;
data e; set d; rename x=longername1 y=verylongname22; run;
proc corr data=e; var longername1 verylongname22 z; run;
proc corr data=d nosimple noprob; var x y; run;
data u; set d(drop=g h); a=x; b=y; c=z; keep a b c; run;
proc corr data=u cov nosimple; var a b; run;
proc corr data=u nosimple; var a b; with c; run;
proc corr data=u noprob; var a b; with c; run;
data s; set d; a=x; b=y; keep g h a b; run;
proc sort data=s; by g h; run;
proc corr data=s; by g h; var a b; run;
proc corr data=d spearman; var x y z; run;
proc corr data=d kendall; var x y z; run;
proc corr data=d hoeffding; var x y z; run;
proc corr data=d pearson spearman kendall; var x y; run;

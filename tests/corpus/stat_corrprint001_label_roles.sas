/* STAT-CORRPRINT-001: SAS 9.4 PROC CORR listing with labels and long names
 * beside COV/CSSCP/SSCP, WITH (labelled or not), FREQ and WEIGHT, and BY
 * groups of two observations (missing probabilities). Invented data;
 * expected output is the SAS 9.4 run of this exact program. */
options nodate nonumber nocenter linesize=160 pagesize=max;
title; footnote;
data d; input x y z w f g $; label x='Height in cm' y='Weight';
datalines;
1 2 4 1 1 A
2 5 3 2 2 A
3 5 6 1 1 B
4 9 5 3 2 B
5 8 7 1 1 C
6 13 9 2 1 C
7 12 8 1 2 D
8 17 10 2 1 D
;
data e; set d; rename x=abcd y=longername1; run;
proc corr data=e cov nosimple; var abcd longername1 z; run;
proc corr data=d csscp sscp nosimple; var x y z; run;
data h; set d; label z='Zed variable'; run;
proc corr data=h; var x y; with z; run;
proc corr data=d nosimple; var x y; with z; run;
proc corr data=d noprob; var x y; with z; run;
proc corr data=d; var x y; freq f; run;
proc corr data=d; var x y; weight w; run;
proc corr data=e; var abcd longername1; with z; run;
proc corr data=h cov; var x y; with z; run;
proc corr data=d; var x y; by g; run;

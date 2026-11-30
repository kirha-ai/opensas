/* STAT-GENMOD-001 close-out: a FORMAT statement inside the step.
   SAS 9.4 (SAS/STAT 15.4), batched run 2026-11-29: `format drug $dfmt.;`
   under the default ORDER=FORMATTED orders and prints the CLASS levels by
   the formatted value (vE wD xC yB zA, the reference level is zA) and the
   parameter rows carry the formatted labels; formats on a Normal model's
   response and regressor leave its listing unchanged. Data: the published
   SAS/STAT ch.51 Example 51.1 rows (drug), reordered, and the published
   Getting Started Normal data (nor); the format is invented. The expected
   listing is the SAS listing of this program with the one blank line SAS
   adds at each page end removed (page separator only). */
options nodate nonumber nocenter linesize=160 pagesize=max;
title; footnote;
data nor;
input x y;
datalines;
0 5
0 7
0 9
1 7
1 10
1 8
2 11
2 9
3 16
3 13
3 14
4 25
4 24
5 34
5 32
5 30
;
data drug;
input drug$ x r n @@;
datalines;
E .2 12 20 C .04 0 10 A .1 1 10 B .2 3 13 D .34 5 10
E .34 15 20 C .15 0 11 A .23 2 12 B .3 4 15 D .6 5 9
E .56 13 15 C .56 1 12 A .67 1 9 B .45 5 16 D .7 8 10
E .8 17 20 C .7 2 12 B .78 5 13
;
proc format; value $dfmt 'A'='zA' 'B'='yB' 'C'='xC' 'D'='wD' 'E'='vE'; run;
title 'T7 format in step, default order';
proc genmod data=drug; class drug; format drug $dfmt.; model r/n = x drug / dist=bin link=logit; run;
title 'T8 format in step, normal';
proc genmod data=nor; format x 5.2 y 4.1; model y = x / dist=normal; run;

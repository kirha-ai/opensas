/* STAT-GENMOD-001 close-out: repeated ORDER= and NAMELEN= on the PROC
   statement (the LAST value is in effect) and the NAMELEN= truncation of
   parameter names (default 20). SAS 9.4 (SAS/STAT 15.4), batched run
   2026-11-29: ORDER=DATA ORDER=INTERNAL prints the CLASS levels A B C D E,
   ORDER=INTERNAL ORDER=DATA prints E C A B D (data order); a 25-character
   regressor prints as its first 20 characters by default and its first 22
   with NAMELEN=30 NAMELEN=22; the parameter-table title centres over the
   whole table. Data: the published SAS/STAT ch.51 Example 51.1 rows (drug),
   reordered, and the published Getting Started Normal data (nor). The
   expected listing is the SAS listing of this program with the one blank
   line SAS adds at each page end removed (page separator only). */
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
title 'T5 order=data order=internal';
proc genmod data=drug order=data order=internal; class drug; model r/n = x drug / dist=bin link=logit; run;
title 'T6 order=internal order=data';
proc genmod data=drug order=internal order=data; class drug; model r/n = x drug / dist=bin link=logit; run;
data longn; set nor; abcdefghijklmnopqrstuvwxy = x; run;
title 'T9 long name default namelen';
proc genmod data=longn; model y = abcdefghijklmnopqrstuvwxy / dist=normal; run;
title 'T10 namelen=30 namelen=22';
proc genmod data=longn namelen=30 namelen=22; model y = abcdefghijklmnopqrstuvwxy / dist=normal; run;

/* expect-rc: 0
 * STAT-GLMMOD-004: OUTDESIGN=/OUTPARM= content and naming (S154 pp.4240-4241).
 * BY groups and passes whose design columns differ: OUTDESIGN= holds the
 * widest matrix, shorter ones padded with missing, COLn unlabelled; OUTPARM=
 * one row per column of each group/pass; _YPASS_ labelled "Dependent variable
 * pass number". Repeated dependents (and a FREQ variable that is also a
 * dependent) get copies <name><n> from the counter of the variable they
 * collide with (shared with its copies), base cut to fit 32 characters,
 * keeping format and label (else labelled with the name);
 * the same holds for a BY variable used as a dependent and for a dependent
 * whose name a copy already took (MODEL y1 y1 y12 -> y1 y12 y123).
 * OUTPARM= CLASS columns: a format with an explicit width (5.1, 3., $10.)
 * sets the length, else a character variable keeps its length. A FREQ
 * variable listed as a dependent keeps its raw value; its FREQ copy f2 is
 * truncated. A width-less format gives its SAS default width: VALUE
 * formats their longest label (used or not), $CHAR./$UPCASE. the variable
 * length, WORDS. 10, BEST. 12, DATE. 7, COMMA. 6, DOLLAR. 6, Z. 1, F. 1,
 * PERCENT. 6, E. 12, YYMMDD. 8 (the SAS run wrote k1-k12 as a list in
 * CLASS/MODEL; spelled out here). Expected listing: nine SAS 9.4 (SAS/STAT 15.4) runs of exactly these
 * steps, 2026-11-29, compared token by token (whitespace-normalised).
 * Invented data.
 */
options nodate nonumber nocenter linesize=120 pagesize=max;
title;
data t;
input g c $ k y1 y2 x;
datalines;
1 a 1 3 4 1
1 b 2 5 . 2
1 a 2 6 7 3
1 b 1 8 2 4
2 a 1 2 3 5
2 b 2 4 5 6
2 c 1 9 . 7
2 c 2 7 8 8
;
/* P1: BY groups with different levels */
proc glmmod data=t outdesign=d1 outparm=p1 noprint; by g; class c; model y1 = c x; run;
proc print data=d1; run; proc print data=p1; run;
proc contents data=d1 varnum; ods select position; run;
proc contents data=p1 varnum; ods select position; run;
/* P2: passes with different columns (y2 missing removes level c entirely in group 2? no BY) */
data t2; set t; if c='c' then y2=.; run;
proc glmmod data=t2 outdesign=d2 outparm=p2 noprint; class c; model y1 y2 = c; run;
proc print data=d2; run; proc print data=p2; run;
/* P3: BY groups, first group has more columns than second */
proc sort data=t out=t3; by descending g; run;
proc glmmod data=t3 outdesign=d3 outparm=p3 noprint; by descending g; class c k; model y1 = c c*k; run;
proc print data=d3; run; proc print data=p3; run;
proc contents data=d3 varnum; ods select position; run;
/* P4: repeated dependents */
proc glmmod data=t outdesign=d4 noprint; class c; model y1 y1 = c; run;
proc print data=d4; run;
proc contents data=d4 varnum; ods select position; run;
proc glmmod data=t outdesign=d5 noprint; class c; model y1 y2 y1 y1 y2 = c; run;
proc print data=d5; run;
proc contents data=d5 varnum; ods select position; run;
/* P5: repeated dependent with a name collision */
data t6; set t; y12 = 100+y1; run;
proc glmmod data=t6 outdesign=d6 noprint; class c; model y1 y12 y1 = c; run;
proc print data=d6; run;
/* P6: repeated dependent + missing pattern passes */
proc glmmod data=t outdesign=d7 noprint; class c; model y2 y1 y2 = c; run;
proc print data=d7; run;
/* P7: 32-character repeated dependent */
data t8; set t; abcdefghijabcdefghijabcdefghij12 = y1; run;
proc glmmod data=t8 outdesign=d8 noprint; class c; model abcdefghijabcdefghijabcdefghij12 abcdefghijabcdefghijabcdefghij12 = c; run;
proc contents data=d8 varnum; ods select position; run;
options nodate nonumber nocenter linesize=120 pagesize=max;
title;
data t;
input g c $ k y1 y2 x;
datalines;
1 a 1 3 4 1
1 b 2 5 . 2
1 a 2 6 7 3
1 b 1 8 2 4
2 a 1 2 3 5
2 b 2 4 5 6
2 c 1 9 . 7
2 c 2 7 8 8
;
/* Q1 BY, same columns */
proc glmmod data=t outdesign=q1 outparm=q1p noprint; by g; model y1 = x; run;
proc contents data=q1 varnum; ods select position; run;
/* Q2 passes, different columns, no BY */
data t2; set t; if c='c' then y2=.; run;
proc glmmod data=t2 outdesign=q2 outparm=q2p noprint; class c; model y1 y2 = c; run;
proc contents data=q2 varnum; ods select position; run;
proc contents data=q2p varnum; ods select position; run;
/* Q3 passes, same columns */
proc glmmod data=t outdesign=q3 noprint; class c; model y1 y2 = c; run;
proc contents data=q3 varnum; ods select position; run;
/* Q4 repeated dependent with label and format */
data t4; set t; label y1='Resp One'; format y1 5.1; run;
proc glmmod data=t4 outdesign=q4 noprint; class c; model y1 y1 = c; run;
proc contents data=q4 varnum; ods select position; run;
proc print data=q4(obs=2); run;
/* Q5 BY + passes with different columns */
proc glmmod data=t2 outdesign=q5 outparm=q5p noprint; by g; class c; model y1 y2 = c; run;
proc print data=q5; run; proc print data=q5p; run;
proc contents data=q5 varnum; ods select position; run;
/* Q6 BY with different columns, one group has passes only */
proc glmmod data=t outdesign=q6 outparm=q6p noprint; by g; class c; model y2 y1 = c; run;
proc print data=q6; run; proc print data=q6p; run;
/* Q7 repeated dependent, BY */
proc glmmod data=t outdesign=q7 noprint; by g; class c; model y1 y1 = c; run;
proc print data=q7; run;
proc contents data=q7 varnum; ods select position; run;
options nodate nonumber nocenter linesize=120 pagesize=max;
title;
data t;
input g c $ k y1 y2 x f w;
datalines;
1 a 1 3 4 1 1 2
1 b 2 5 . 2 2 1
1 a 2 6 7 3 1 1
2 c 1 9 . 7 1 3
;
proc glmmod data=t outdesign=r1 noprint; class c; freq f; weight w; model y1 y1 = c; run;
proc contents data=r1 varnum; ods select position; run;
data t2; set t; w2=w; run;
proc glmmod data=t2 outdesign=r2 noprint; class c; weight w2; model y1 w y1 = c; run;
proc contents data=r2 varnum; ods select position; run;
proc glmmod data=t outdesign=r3 noprint; class c; freq f; model y1 f f = c; run;
proc contents data=r3 varnum; ods select position; run;
options nosyntaxcheck;
data a;
input g $ y1 y12 b;
datalines;
a 4 6 1
a 5 7 1
b 6 8 2
c 8 . 2
;
proc glmmod data=a outdesign=d1 noprint;
by b;
class g;
model b b = g;
run;
proc glmmod data=a outdesign=d2 noprint;
class g;
model y1 y1 y12 = g;
run;
proc contents data=d1 varnum; ods select position; run;
proc print data=d1; run;
proc contents data=d2 varnum; ods select position; run;
proc print data=d2; run;
data a;
input g $ y1 y12 y13;
datalines;
a 4 6 1
b 6 8 2
;
proc glmmod data=a outdesign=e1 noprint; class g; model y1 y1 y12 y12 y1 = g; run;
proc contents data=e1 varnum; ods select position; run;
proc glmmod data=a outdesign=e2 noprint; class g; model y1 y13 y1 y1 y12 = g; run;
proc contents data=e2 varnum; ods select position; run;
data t;
input g c $ k y1;
format k 5.1;
datalines;
1 a 1 3
1 b 2 5
2 a 1 2
2 c 2 7
;
proc glmmod data=t outparm=p3 outdesign=d3 noprint; by g; class c k; model y1 = c c*k; run;
proc contents data=p3 varnum; ods select position; run;
proc print data=p3; run;
data u; length c $ 3; set t; run;
proc glmmod data=u outparm=p4 noprint; class c k; model y1 = c k; run;
proc contents data=p4 varnum; ods select position; run;
data t;
input c $ n y1 f;
format n 3.; format c $10.;
datalines;
a 1 3 1.7
b 2 5 2
a 2 2 1
b 1 7 3.2
;
proc glmmod data=t outparm=p8 outdesign=d8 noprint; class c n; freq f; model y1 f = c n; run;
proc contents data=p8 varnum; ods select position; run;
proc print data=d8; run;
proc format;
value lng 1='One' 2='Two' 3='A very long unused label';
value $cf 'a'='Alpha' 'b'='Bee' 'z'='Zeta zeta zeta';
run;
data t;
input c $ d $ e $ k1-k12 y1;
format k1 words. k2 best. k3 date. k4 comma. k5 dollar. k6 z. k7 lng. k8 8. k9 f. k10 percent. k11 e. k12 yymmdd.;
format c $cf. d $upcase. e $char.;
datalines;
a a a 1 1 1 1 1 1 1 1 1 1 1 1 3
b b b 2 2 2 2 2 2 2 2 2 2 2 2 5
a b a 1 2 1 2 1 2 1 2 1 2 1 2 2
;
proc glmmod data=t outparm=p noprint; class c d e k1 k2 k3 k4 k5 k6 k7 k8 k9 k10 k11 k12; model y1 = c d e k1 k2 k3 k4 k5 k6 k7 k8 k9 k10 k11 k12; run;
proc contents data=p varnum; ods select position; run;
data t; length d e $ 3; input d $ e $ y1; format d $upcase. e $char.;
datalines;
a a 3
b b 5
;
proc glmmod data=t outparm=p noprint; class d e; model y1 = d e; run;
proc contents data=p varnum; ods select position; run;

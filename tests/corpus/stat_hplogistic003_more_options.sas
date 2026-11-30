/* STAT-HPLOGISTIC-003: ORDER=INTERNAL on a formatted CLASS variable and
 * response, UPCASE of a formatted CLASS variable, global REF= without PARAM=
 * and under PARAM=GLM, PARAM=REF with long formatted levels, a FORMAT
 * statement on a BY variable, STB with FREQ, WEIGHT, CL and DDFM=RESIDUAL,
 * CLASS ORDER=FREQ with a FREQ statement and with tied counts, OFFSET= with
 * FREQ, WEIGHT and NOINT. Published Getting Started data (Chapter 61, first
 * 47 rows) with derived invented variables. Expected = the SAS 9.4 listing
 * of this program (batched run 2026-11-29), "Number of Threads" 1 for the
 * machine-specific 2.
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
title; footnote;
data getStarted;
input C$ y x1-x10;
datalines;
D 0 10.2 6 1.6 38 15 2.4 20 0.8 8.5 3.9
F 1 12.2 6 2.6 42 61 1.5 10 0.6 8.5 0.7
D 1 7.7 1 2.1 38 61 1 90 0.6 7.5 5.2
J 1 10.9 7 3.5 46 42 0.3 0 0.2 6 3.6
E 0 17.3 6 3.8 26 47 0.9 10 0.4 1.5 4.7
A 0 18.7 4 1.8 2 34 1.7 80 1 9.5 2.2
B 0 7.2 1 0.3 48 61 1.1 10 0.8 3.5 4
D 0 0.1 3 2.4 0 65 1.6 70 0.8 3.5 0.7
H 1 2.4 4 0.7 38 22 0.2 20 0 3 4.2
J 0 15.6 7 1.4 0 98 0.3 0 1 5 5.2
J 0 11.1 3 2.4 42 55 2.2 60 0.6 4.5 0.7
F 0 4 6 0.9 4 36 2.1 30 0.8 9 4.6
A 0 6.2 2 1.8 14 79 1.1 70 0.2 0 5.1
H 0 3.7 3 0.8 12 66 1.3 40 0.4 0.5 3.3
A 1 9.2 3 2.3 48 51 2.3 50 0 6 5.4
G 0 14 3 2 18 12 2.2 0 0 3 3.4
E 1 19.5 6 3.7 26 81 0.1 30 0.6 5 4.8
C 0 11 3 2.8 38 9 1.7 50 0.8 6.5 0.9
I 0 15.3 7 2.2 20 98 2.7 100 0.4 7 0.8
H 1 7.4 4 0.5 28 65 1.3 60 0.2 9.5 5.4
F 0 11.4 2 1.4 42 12 2.4 10 0.4 1 4.5
C 1 19.4 1 0.4 42 4 2.4 10 0 6.5 0.1
G 0 5.9 4 2.6 12 57 0.8 50 0.4 2 5.8
G 1 15.8 6 3.7 34 8 1.3 90 0.6 2.5 5.7
I 0 10 3 1.9 16 80 3 90 0.4 9.5 1.9
E 0 15.7 1 2.7 32 25 1.7 20 0.2 8.5 6
G 0 11 5 2.9 48 53 0.1 50 1 3.5 1.2
J 1 16.8 0 0.9 14 86 1.4 40 0.8 9 5
D 1 11 4 3.2 48 63 2.8 90 0.6 0 2.2
J 1 4.8 7 3.6 24 1 2.2 20 1 8.5 0.5
J 1 10.4 5 2 42 56 1 20 0 3.5 4.2
G 0 12.7 7 3.6 8 56 2.1 70 1 4.5 1.5
G 0 6.8 1 3.2 30 27 0.6 0 0.8 2 5.6
E 0 8.8 0 3.2 2 67 0.7 10 0.4 1 5
I 1 0.2 0 2.9 10 41 2.3 60 0.2 9 0.3
J 1 4.6 7 3.9 50 61 2.1 50 0.4 3 4.9
J 1 2.3 2 3.2 36 98 0.1 40 0.6 4.5 4.3
I 0 10.8 3 2.7 28 58 0.8 80 0.8 3 6
B 0 9.3 2 3.3 44 44 0.3 50 0.8 5.5 0.4
F 0 9.2 6 0.6 4 64 0.1 0 0.6 4.5 3.9
D 0 7.4 0 2.9 14 0 0.2 30 0.8 7.5 4.5
G 0 18.3 3 3.1 8 60 0.3 60 0.2 7 1.9
F 0 5.3 4 0.2 48 63 2.3 80 0.2 8 5.2
C 0 2.6 5 2.2 24 4 1.3 20 0 2 1.4
F 0 13.8 4 3.6 4 7 1.1 10 0.4 3.5 1.9
B 1 12.4 6 1.7 30 44 1.1 60 0.2 6 1.5
I 0 1.3 1 1.3 8 53 1.1 70 0.6 7 0.8
;
data g4; set getStarted; length g $1 h $1 k $1 u $1; g=substr('pqr', mod(_n_,3)+1, 1); h=substr('uv', mod(_n_,2)+1, 1);
k=substr('wxyz', mod(_n_,4)+1, 1); n=mod(_n_,3)+1; u=g; if mod(_n_,5)=0 then u=upcase(g);
f='s'; if _n_<=50 then f='t'; if _n_<=20 then f='m'; run;
proc format; value $gfm 'p'='Pe' 'q'='Qu' 'r'='Pe'; value nfm 1='one' 2='two' 3='three'; value yfm 0='No' 1='Yes'; run;
proc format; value $lfm 'p'='alphabetical' 'q'='bq' 'r'='cr'; value gord 1='z' 2='a' 3='m'; run;
data g5; set g4; w=1+mod(_n_,3); fr=1+mod(_n_,2); run;
data gs; set g4; run; proc sort data=gs; by h; run;
title 'F01 internal fmt class'; proc hplogistic data=g4; format n gord.; class n(order=internal); model y = n x2; run;
title 'F02 internal fmt resp'; proc hplogistic data=g4; format y yfm.; model y(order=internal) = x2; run;
title 'F03 upcase fmt'; proc hplogistic data=g4; format g $gfm.; class g / upcase; model y = g x2; run;
title 'F04 global ref glm'; proc hplogistic data=g4; class g h / ref=first; model y = g h x2; run;
title 'F05 global ref glm explicit'; proc hplogistic data=g4; class g / ref=first param=glm; model y = g x2; run;
title 'F06 long ref'; proc hplogistic data=g4; format g $lfm.; class g / param=ref; model y = g x2; run;
title 'F07 by fmt'; proc hplogistic data=gs; format h $upcase.; by h; model y = x2; run;
title 'F08 stb freq'; proc hplogistic data=g5; class g; model y = g x2 / stb; freq fr; run;
title 'F09 stb weight'; proc hplogistic data=g5; model y = x2 / stb; weight w; run;
title 'F10 stb cl'; proc hplogistic data=g5; model y = x2 / stb cl; run;
title 'F11 stb ddfm'; proc hplogistic data=g5; model y = x2 / stb ddfm=residual; run;
title 'F12 class freq order'; proc hplogistic data=g5; class g(order=freq); model y = g x2; freq fr; run;
title 'F13 class freq tie'; data t2; set g4; if _n_ <= 45; run; proc hplogistic data=t2; class g(order=freq); model y = g x2; run;
title 'F14 offset freq'; proc hplogistic data=g5; model y = x2 / offset=x8; freq fr; run;
title 'F15 offset weight'; proc hplogistic data=g5; model y = x2 / offset=x8; weight w; run;
title 'F16 offset noint'; proc hplogistic data=g5; model y = x2 / offset=x8 noint; run;

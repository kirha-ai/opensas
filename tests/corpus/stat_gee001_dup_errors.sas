/* expect-rc: 1
 * STAT-GEE-001: two MODEL / REPEATED / WEIGHT statements and a third response level present only in a dropped row (each a SAS ERROR).
 * Getting Started published sample data (Children). Expected listing is the
 * SAS 9.4 / SAS/STAT 15.4 output of the same program (batched reference run,
 * dev5 close-out); only the blank page-break line before each title was dropped.
 */
options nocenter linesize=160 pagesize=max nosyntaxcheck;
data Children;
input ID City$ @@;
do i=1 to 4;
input Age Smoke Symptom @@;
output;
end;
datalines;
1 steelcity 8 0 1 9 0 1 10 0 1 11 0 0
2 steelcity 8 2 1 9 2 1 10 2 1 11 1 0
3 steelcity 8 2 1 9 2 0 10 1 0 11 0 0
4 greenhills 8 0 0 9 1 1 10 1 1 11 0 0
5 steelcity 8 0 0 9 1 0 10 1 0 11 1 0
6 greenhills 8 0 1 9 0 0 10 0 0 11 0 1
7 steelcity 8 1 1 9 1 1 10 0 1 11 0 0
8 greenhills 8 1 0 9 1 0 10 1 0 11 2 0
9 greenhills 8 2 1 9 2 0 10 1 1 11 1 0
10 steelcity 8 0 0 9 0 0 10 0 0 11 1 0
11 steelcity 8 1 1 9 0 0 10 0 0 11 0 1
12 greenhills 8 0 0 9 0 0 10 0 0 11 0 0
13 steelcity 8 2 1 9 2 1 10 1 0 11 0 1
14 greenhills 8 0 1 9 0 1 10 0 0 11 0 0
15 steelcity 8 2 0 9 0 0 10 0 0 11 2 1
16 greenhills 8 1 0 9 1 0 10 0 0 11 1 0
17 greenhills 8 0 0 9 0 1 10 0 1 11 1 1
18 steelcity 8 1 1 9 2 1 10 0 0 11 1 0
19 steelcity 8 2 1 9 1 0 10 0 1 11 0 0
20 greenhills 8 0 0 9 0 1 10 0 1 11 0 0
21 steelcity 8 1 0 9 1 0 10 1 0 11 2 1
22 greenhills 8 0 1 9 0 1 10 0 0 11 0 0
23 steelcity 8 1 1 9 1 0 10 0 1 11 0 0
24 greenhills 8 1 0 9 1 1 10 1 1 11 2 1
25 greenhills 8 0 1 9 0 0 10 0 0 11 0 0
;
title "E01 two MODEL";
proc gee data=Children descending; class ID City; model Symptom = City Age / dist=bin link=logit; model Symptom = City Age Smoke / dist=bin link=logit;
repeated subject=ID / type=exch; run;
title "F01 two REPEATED";
proc gee data=Children descending; class ID City; model Symptom = City Age Smoke / dist=bin link=logit;
repeated subject=ID / type=exch; repeated subject=ID / type=exch corrw; run;
title "G01 two WEIGHT";
data w1; set Children; w=0.5+mod(ID+Age,3)*0.5; w2=1; run;
proc gee data=w1 descending; class ID City; model Symptom = City Age Smoke / dist=bin link=logit;
repeated subject=ID / type=exch; weight w; weight w2; run;
data r1; set Children; output; if ID=1 and Age=8 then do; Symptom=2; Age=.; output; end;
  if ID=2 and Age=8 then do; City='zzz'; Smoke=.; output; end; run;
title "I01 resp level and class level only in dropped rows";
proc gee data=r1 descending; class ID City; model Symptom = City Age Smoke / dist=bin link=logit;
repeated subject=ID / type=exch; run;

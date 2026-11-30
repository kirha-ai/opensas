/* STAT-GEE-001: dropped observations, Class Level Information and cluster
 * counting. A non-SUBJECT CLASS level seen only in a dropped row (missing
 * covariate, response, FREQ=0 or WEIGHT=0) is listed but not a parameter;
 * the correlation dimension counts every row read in a cluster; subject
 * levels after the last one with used rows are not clusters, earlier ones
 * are clusters of size 0.
 * Getting Started published sample data (Children). Expected listing is the
 * SAS 9.4 / SAS/STAT 15.4 output of the same program (dev5 close-out run);
 * only the blank page-break line before each title was dropped.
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
%macro g(ds, title, extra=, opts=, model=City Age Smoke, class=ID City);
title "&title";
proc gee data=&ds descending; class &class; model Symptom = &model / dist=bin link=logit;
repeated subject=ID / type=exch &opts; &extra run;
%mend;
data s1; set Children; output; if ID=2 and Age=8 then do; Smoke=.; output; end; run;
%g(s1, S1 extra dropped row same level, opts=corrw)
data s2; set Children; output; if ID=2 and Age=8 then do; City='aaa'; Symptom=.; output; end; run;
%g(s2, S2 level only in missing-response row)
data s3; set Children; output; if ID=2 and Age=8 then do; City='zzz'; Smoke=.; output; end; run;
%g(s3, S3 level zzz only in dropped row, opts=corrw)
data s5; set Children; f=1; output; if ID=2 and Age=8 then do; ID=26; City='aaa'; f=0; output; end; run;
%g(s5, S5 level only in FREQ=0 row new subject, extra=freq f;)
data s7; set Children; w=1; output; if ID=2 and Age=8 then do; City='aaa'; w=0; output; end; run;
%g(s7, S7 level only in WEIGHT=0 row, extra=weight w;)
data e1; set Children; output; if ID=25 then do; ID=26; City=' '; output; end; run;
%g(e1, E1 trailing subject dropped by missing CLASS)
data e2; set Children; if ID=12 then Smoke=.; run;
%g(e2, E2 middle cluster dropped)
data e4; set Children; if ID=25 then Smoke=.; if ID=3 and Age=8 then Smoke=.; run;
%g(e4, E4 last cluster dropped plus a partial)

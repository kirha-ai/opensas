/* STAT-GEE-001: CONVERGE= stopping rule and FREQ+WEIGHT together.
 * SAS 9.4 stops at the FIRST update whose maximum difference is below
 * CONVERGE=; the difference is relative when |estimate| > 0.008 (not the
 * 0.08 of p.3440), absolute otherwise. The gh cases scale one 0/1 covariate
 * so its estimate sits just above / below 0.008 (QICu last digit differs).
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
data fw; set Children; f=1; if ID<=5 then f=2; w=0.5+mod(ID+Age,3)*0.5; run;
%g(fw, FW1 FREQ and WEIGHT, extra=freq f; weight w;)
data fw2; set Children; f=1+mod(ID,3); w=1+mod(ID*Age,4)*0.25; run;
%g(fw2, FW2 FREQ and WEIGHT held out, extra=freq f; weight w;, opts=covb)
data g1; set Children; gh=(City='greenhil')*5.0967875652; run;
%g(g1, G1 estimate 0.0082 relative, model=gh Age Smoke, class=ID)
data g2; set Children; gh=(City='greenhil')*5.3581612865; run;
%g(g2, G2 estimate 0.0078 absolute, model=gh Age Smoke, class=ID)
%g(Children, C1 CONVERGE=1E-3, opts=converge=1e-3)
data g3; set Children; gh=(City='greenhil')*46.4373978163; run;
%g(g3, C7 CONVERGE=1E-5 estimate 0.0009 absolute, model=gh Age Smoke, class=ID, opts=converge=1e-5)
%g(Children, C5 CONVERGE=1E-5, opts=converge=1e-5)

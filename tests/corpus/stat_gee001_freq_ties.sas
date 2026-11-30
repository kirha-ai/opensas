/* STAT-GEE-001: ORDER=FREQ level order. Levels start in formatted-text order
 * and are Shell-sorted (gaps n/2, n/4, ..., 1) by descending frequency, which
 * reorders ties (T2, T3 were predicted before the SAS run; a stable order
 * gives ECADB / FBDACE). Frequencies count all rows read, dropped rows
 * included, and the design keeps that order restricted to used levels (D1,
 * D2). Getting Started published sample data (Children). Expected listing is
 * the SAS 9.4 / SAS/STAT 15.4 output of the same program (dev5 close-out 3);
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
%macro g(ds, title, extra=, opts=, popts=descending, model=City Age Smoke, class=ID City);
title "&title";
proc gee data=&ds &popts; class &class; model Symptom = &model / dist=bin link=logit;
repeated subject=ID / type=exch &opts; &extra run;
%mend;
data t2; set Children; length grp $1; grp=substr("EDCBAEDCAEC", mod(_n_-1,11)+1, 1); run;
%g(t2, T2 ORDER=FREQ ties EDCBAEDCAEC, popts=order=freq descending, model=grp Age, class=ID grp)
data t3; set Children; length grp $1; grp=substr("FEDCBAFDBF", mod(_n_-1,10)+1, 1); run;
%g(t3, T3 ORDER=FREQ ties FEDCBAFDBF, popts=order=freq descending, model=grp Age, class=ID grp)
data t4; set Children; grp=put(mod(ID,4),1.); run;
%g(t4, T4 ORDER=FREQ four levels 24 28 24 24, popts=order=freq descending, model=grp Age Smoke, class=ID grp)
data r2; set Children; output; if ID=2 and Age=8 then do; City='aaa'; Smoke=.; output; end; run;
%g(r2, D1 ORDER=FREQ level only in dropped row, popts=order=freq descending)
data d2; set Children; output; if ID<=15 and Age=8 then do; City='greenhil'; Smoke=.; output; end; run;
%g(d2, D2 ORDER=FREQ dropped rows change ranking, popts=order=freq descending)

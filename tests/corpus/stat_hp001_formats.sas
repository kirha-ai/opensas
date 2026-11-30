/* STAT-HP-001: "Working with Formats" (SAS/STAT 15.4 Chapter 21, physical
 * pp.556-557) and the HP CLASS ORDER=FORMATTED default (Chapter 22, p.561).
 * PROC HPREG CLASS levels are formatted values: a numeric CLASS variable with
 * no explicit format is levelized and sorted by internal value, a user format
 * in a FORMAT statement merges raw values into one level, a format attached in
 * a DATA step behaves the same as the FORMAT statement, and two formatted CLASS
 * variables work together. Invented data. Expected words: the SAS 9.4 listing
 * of this program (sasrun probe, 2026-11-29) with the machine-specific
 * "Number of Threads" value 2 replaced by the requested NTHREADS=1, which is
 * what opensas truthfully computes on.
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
title; footnote;
proc format;
 value $grp 'A'='Group one' 'B'='Group one' 'C'='Grp 2';
 value zf 1='low' 2-3='mid' other='high';
run;
data sample;
 input x z y group $ weight freq;
 datalines;
1 1 4 A 1 1
2 1 6 A 2 1
3 2 7 C 1 2
4 1 9 A 1 1
5 3 13 C 2 1
6 2 12 A 1 1
7 4 17 B 1 1
8 3 19 B 2 2
9 5 20 C 1 1
10 3 23 B 1 1
11 5 25 B 2 1
12 4 24 C 1 1
;
run;
title 'P1 numeric class unformatted';
proc hpreg data=sample; class z; model y=x z;  performance nthreads=1; run;
title 'P2 char class FORMAT statement merging';
proc hpreg data=sample; class group; model y=x group; format group $grp.;  performance nthreads=1; run;
title 'P3 numeric class user format';
proc hpreg data=sample; class z; model y=x z; format z zf.;  performance nthreads=1; run;
data fmtd; set sample; format group $grp.; run;
title 'P4 format attached in data';
proc hpreg data=fmtd; class group; model y=x group;  performance nthreads=1; run;
title 'P5 both classes';
proc hpreg data=fmtd; class z group; model y=x z group; format z zf.;  performance nthreads=1; run;

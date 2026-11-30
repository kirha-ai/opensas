/* expect-rc: 2
   STAT-GEE-001 boundary: TITLE1 and TITLE3 without TITLE2 under BY groups.
   A real SAS 9.4 run (2026-11-29) prints a blank line for the unset
   TITLE2 on every BY page; the shared title lines drop it, so the step
   must fail visibly (D-009 gap) and print no
   table. TITLE lines alone repeat per BY page (stat_gee001_by_titles.sas).
   The Getting Started Children data. */
options nodate nonumber nocenter linesize=160 pagesize=max;
title; footnote;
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
;
run;
proc sort data=Children out=ch; by City; run;
title1 'G3 first'; title3 'G3 third';
proc gee data=ch; by City; class ID; model Symptom = Age Smoke / dist=bin; repeated subject=ID / type=exch; run;

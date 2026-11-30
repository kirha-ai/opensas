/* STAT-GEE-001: TITLE lines repeat on every BY page: each BY group starts a
   page with the titles (one title; title + title2), a blank
   line and the BY line. The Getting Started Children data sorted by City.
   Expected listing: real SAS 9.4 / SAS/STAT 15.4 run of this program
   (2026-11-29), blank lines at step boundaries dropped per corpus
   convention. FOOTNOTE lines with BY groups stay a loud gap
   (stat_gee001_by_footnote_gap.sas), as does an unset lower-numbered TITLE
   (SAS prints a blank line for it; stat_gee001_by_title_gap.sas). */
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
title 'G2 one';
proc gee data=ch; by City; class ID; model Symptom = Age Smoke / dist=bin; repeated subject=ID / type=exch; run;
title 'G1 main'; title2 'G1 second';
proc gee data=ch; by City; class ID; model Symptom = Age Smoke / dist=bin; repeated subject=ID / type=exch; run;

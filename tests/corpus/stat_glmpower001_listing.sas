/* STAT-GLMPOWER-001: PROC GLMPOWER exemplary data, CLASS, saturated MODEL,
 * WEIGHT, CONTRAST, BY and one POWER statement solving for power.
 * Expected listing: SAS/STAT 15.4 reference output of the Getting Started
 * exemplary data (published users guide ch.55 example data), with
 * the PLOT statement of the second step left out (graph only; the tables are
 * unchanged, PLOT itself is a gap in stat_glmpower001_gaps.sas).
 * Independent check of the contrast row: L = (1/2)(mu.1 - mu.3) per variety,
 * cell sizes 6,12,12 (weights 1,2,2 of 10, N=60): Var = sigma^2/8,
 * lambda = 6.5^2 * 8 / 25 = 13.52, F(1,54) power 0.951.
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
title; footnote;
data Exemplary;
do Variety = 1 to 2;
do Exposure = 1 to 3;
input Height @@;
output;
end;
end;
datalines;
14 16 21
10 15 16
;
proc glmpower data=Exemplary;
class Variety Exposure;
model Height = Variety | Exposure;
power
stddev = 5
ntotal = 60
power = .;
run;
proc glmpower data=Exemplary;
class Variety Exposure;
model Height = Variety | Exposure;
power
stddev = 4 6.5
ntotal = 60
power = .;
run;
data Weighted;
input Variety $ Exposure $ HeightOrig HeightNew Weight;
datalines;
1 1 14 15 1
1 2 16 16 2
1 3 21 20 2
2 1 10 11 1
2 2 15 14 2
2 3 16 15 2
;
proc glmpower data=Weighted;
class Variety Exposure;
model HeightOrig HeightNew = Variety | Exposure;
weight Weight;
contrast 'Exposure=1 vs Exposure=3' Exposure 1 0 -1;
power
stddev = 5
ntotal = 60
power = .;
run;
data _oracle_input; set Exemplary; do _oracle_by=1 to 2; output; end; run;
proc sort data=_oracle_input; by _oracle_by; run;
proc glmpower data=_oracle_input;
by _oracle_by;
class Variety Exposure;
model Height = Variety | Exposure;
power
stddev = 5
ntotal = 60
power = .;
run;

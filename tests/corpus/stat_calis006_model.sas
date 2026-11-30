/* STAT-CALIS-006: the MODEL statement in a single-group analysis (p.1605:
 * model number, LABEL=/NAME=; `Model i.` title prefixes, the Model and
 * Model Label rows of Modeling Information, a label line above each model
 * table) and PATH parameter names (pp.1728-1729: named, `root__` ->
 * root1.., `__` and unnamed -> _Parm1.., a name equal to a variable name,
 * a list shorter than the paths), also with CORR and BY. Expected listing
 * = SAS 9.4 / SAS/STAT 15.4 run of this program (2026-11-29), except the
 * Optimization Start gradients and Max Abs Gradient Element, where SAS
 * prints floating-point residue (~1e-15) and the exact value of the
 * saturated model is 0 (user decision 2026-11-29). Invented data.
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
data sample;
 input x z y group $ weight freq;
 datalines;
1 1 4 A 1 1
2 1 6 A 2 1
3 2 7 A 1 2
4 1 9 A 1 1
5 3 13 A 2 1
6 2 12 A 1 1
7 4 17 B 1 1
8 3 19 B 2 2
9 5 20 B 1 1
10 3 23 B 1 1
11 5 25 B 2 1
12 4 24 B 1 1
;
run;
proc sort data=sample out=sorted; by group; run;
title "Case 1";
proc calis data=sample; model 1; path y <=== x z; run;
title "Case 2";
proc calis data=sample; model 1 / label='My Model'; path y <=== x z; run;
title "Case 3";
proc calis data=sample; model 3 / name=abc; path y <=== x z; run;
title "Case 4";
proc calis data=sample; path y <=== x z = b1 b2; run;
title "Case 5";
proc calis data=sample; path y <=== x z = g__ g__; run;
title "Case 6";
proc calis data=sample; path y <=== x z = __ __; run;
title "Case 7";
proc calis data=sample; path y <=== x z = y b2; run;
title "Case 8";
proc calis data=sample; path y <=== x z = b1; run;
title "Case 9";
proc calis data=sample; model 2 / label="Long label for the model"; path y <=== x z = __ b2; run;
title "Case 10";
proc calis data=sample; path y <=== x z = g__ __; run;
title "Case 11";
proc calis data=sample corr; model 1 / label='Corr Model'; path y <=== x z; run;
title "Case 12";
proc calis data=sorted; by group; model 4; path y <=== x z = p__ p__; run;
title "Case 13";
proc calis data=sample; model 1 / label='A rather long label for this single model, more than forty'; path y <=== x; run;
title "Case 14";
proc calis data=sample; model 1 / label=Unquoted; path y <=== x = beta; run;
title "Case 15";
proc calis data=sample corr; model 2; path y <=== x z; run;

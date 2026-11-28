/* STAT-TRANSREG-001: the documented main-effects ANOVA example (ch.126
   Getting Started) without its OUTPUT statement (STAT-TRANSREG-018).
   Expected listing: SAS 9.4 reference run of this exact step (matches the
   oracle documented_feature step). No deletions, so no iteration history. */
options nodate nonumber nocenter linesize=160 pagesize=max;
title 'Introductory Main-Effects ANOVA Example';
data a;
input y x1 $ x2 $;
datalines;
8 a a
7 a a
4 a b
3 a b
5 b a
4 b a
2 b b
1 b b
8 c a
7 c a
5 c b
2 c b
;
proc transreg ss2;
model identity(y) = class(x1 x2 / effects);
run;

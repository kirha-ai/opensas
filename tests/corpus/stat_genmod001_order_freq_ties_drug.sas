/* STAT-GENMOD-001 close-out: ORDER=FREQ with tied CLASS level frequencies.
   SAS 9.4 (SAS/STAT 15.4), runs of 2026-11-29: with level counts
   E 4, C 4, A 3, B 4, D 3 (data order E C A B D) SAS prints the levels
   C B E D A (Shell sort by descending frequency from formatted order; see
   stat_genmod001_order_freq_ties.sas). Expected listing: the SAS listing of
   this exact program. Data: the published SAS/STAT ch.51 Example 51.1
   rows (drug), reordered. */
options nodate nonumber nocenter linesize=160 pagesize=max;
title; footnote;
data drug;
input drug$ x r n @@;
datalines;
E .2 12 20 C .04 0 10 A .1 1 10 B .2 3 13 D .34 5 10
E .34 15 20 C .15 0 11 A .23 2 12 B .3 4 15 D .6 5 9
E .56 13 15 C .56 1 12 A .67 1 9 B .45 5 16 D .7 8 10
E .8 17 20 C .7 2 12 B .78 5 13
;
proc genmod data=drug order=freq; class drug; model r/n = x drug / dist=bin link=logit; run;

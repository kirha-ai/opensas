/* expect-rc: 1
 * STAT-COMMON-024: with ODS Graphics off, SAS 9.4 prints the GENMOD listing
 * and only warns "You must enable ODS graphics before requesting plots."
 * at exit status 1 like other SAS warnings (once per step, even for two EFFECTPLOT statements or an X= that would be
 * an error with graphics on). Expected listing: the SAS 9.4 reference listing
 * of the same model. Invented data.
 */
options nosyntaxcheck nodate nonumber nocenter linesize=160 pagesize=max;
title;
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
ods graphics off;
proc genmod data=sample; model y=x z / dist=normal; effectplot fit(x=x); effectplot fit(x=group); run;

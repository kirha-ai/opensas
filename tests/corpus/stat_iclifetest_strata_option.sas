/* expect-rc: 1
 * STAT-ICLIFETEST-001: the ICLIFETEST STRATA statement takes no options
 * (SAS/STAT 15.4 p.5165); SAS 9.4 reports a syntax error at the slash, so
 * this is a user error. Invented data.
 */
data cens;
input lo hi arm $ grp $;
datalines;
0 4 A X
2 6 A Y
5 . B X
1 7 B Y
;
run;
proc iclifetest data=cens impute(seed=1);
time (lo, hi);
strata arm / group=grp;
run;

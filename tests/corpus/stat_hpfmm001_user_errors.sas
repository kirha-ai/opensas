/* expect-rc: 1
 * STAT-HPFMM-001: documented invalid declarations stop the PROC HPFMM step
 * with the SAS 9.4 messages (batched SAS run, 2026-11-28): no MODEL
 * statement, NAMELEN= outside 20..200, a character FREQ variable, duplicate
 * FREQ/WEIGHT statements, ORDER= (not an HPFMM option), CRITERION=DIC and an
 * unsorted BY variable. Nothing is listed. Invented data.
 */
options nosyntaxcheck;
data a;
input y f w g $;
datalines;
1.2 2 1 B
2.5 1 2 A
3.1 1 1 B
;
run;
proc hpfmm data=a seed=1;
run;
proc hpfmm data=a seed=1 namelen=300;
model y = ;
run;
proc hpfmm data=a seed=1;
model y = / k=2;
freq g;
run;
proc hpfmm data=a seed=1;
model y = / k=2;
freq f;
freq w;
run;
proc hpfmm data=a order=data;
model y = ;
run;
proc hpfmm data=a criterion=dic;
model y = ;
run;
proc hpfmm data=a;
by g;
model y = ;
run;

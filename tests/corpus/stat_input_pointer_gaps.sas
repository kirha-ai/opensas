/* expect-rc: 2
 * STAT-INPUT-001: a negative relative pointer `+(-1)` after a held list read
 * is valid SAS (real SAS 9.4: `input a $ @; input +(-1) b $2.;` on `ab cd`
 * gives a=ab b=c) but not implemented: it fails visibly, never a guessed
 * column. Invented data. */
data g1;
  input a $ @;
  input +(-1) b $2.;
datalines;
ab cd
;
run;

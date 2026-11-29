/* expect-rc: 2
 * STAT-GLMMOD-004: OUTPARM= CLASS column length for a width-less format
 * whose SAS default width was not probed (MMDDYY., a PICTURE format) must
 * fail visibly (D-009 gap), not guess a length. Invented data.
 */
options nosyntaxcheck;
proc format; picture pp low-high = '009'; run;
data t;
input k m y1;
format k mmddyy. m pp.;
datalines;
1 1 3
2 2 5
;
proc glmmod data=t outparm=p1 noprint; class k; model y1 = k; run;
proc glmmod data=t outparm=p2 noprint; class m; model y1 = m; run;

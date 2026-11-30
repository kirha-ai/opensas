/* expect-rc: 2
 * STAT-DATASET-007: PROC REG OUTSSCP= (TYPE=SSCP) with an observation whose
 * WEIGHT is zero or negative: how SAS counts it in the N row is unverified,
 * so the member is not written and the step fails visibly (D-009 gap)
 * instead of guessing.
 * Invented data.
 */
data a; input x y w; datalines;
1 4 1
2 6 0
3 7 2
;
proc reg data=a outsscp=s noprint; weight w; model y=x; run; quit;

/* STAT-ANOVA-003: very large F values and sums of squares (invented data;
 * expected listing from SAS 9.4, 2026-11-28, tokens compared in order).
 * - F prints in the 7.2 format with its overflow: 63920.2, 639747, 6399200,
 *   6.4E7 ... 6.4E12.
 * - The SS / Mean Square columns switch to BEST12. once the largest value
 *   reaches 1E11 (99900812290 whole with 0 decimals, 100100628019 BEST12.,
 *   so Error prints 5.625).
 * - EFFECTSIZE with F 99045..495654, every noncentrality limit below 1E6.
 * Scales beyond 1E13 are left out: there both SAS and opensas lose the error
 * SS to floating-point cancellation and the noise differs. */
options nodate nonumber nocenter linesize=160 pagesize=max;
ods graphics off;
data h; do grp=1 to 12; sep=10**(grp/2);
 do g=1 to 3; do r=1 to 4; y = g*sep + mod(r*7+g*3,5)/2; output; end; end; end; run;
proc anova data=h; by grp; class g; model y = g; run;
data b; input grp sep @@;
 do g=1 to 3; do r=1 to 4; y = g*sep + mod(r*7+g*3,5)/2; output; end; end;
datalines;
1 111243.0 2 111748.0 3 111859.7 5 35355.3
;
proc anova data=b; by grp; class g; model y = g; run;
data e; do k=0 to 7; sep=10**(2+k*0.05);
 do g=1 to 2; do r=1 to 11; y = g*sep + mod(r*7+g*3,5)/2; output; end; end; end; run;
proc anova data=e; by k; class g; model y = g / effectsize; run;

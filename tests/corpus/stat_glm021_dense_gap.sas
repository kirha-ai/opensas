/* expect-rc: 2
 * STAT-GLM-021 (S154 p.4162, Memory): X'X needs 8m^2 bytes for m design
 * columns. SAS 9.4 runs this sparse 200x200 interaction (400 observed cells,
 * so under the 32,767-level limit; verified by a SAS run), but the opensas
 * full-rank design has 40,000 columns (12.8 GB for X'X). opensas refuses
 * dense matrices above 1 GiB with a visible D-009 gap instead of thrashing
 * or printing a partial listing. Invented data.
 */
options nosyntaxcheck nodate nonumber nocenter linesize=160 pagesize=max;
title;
data sp; do i=0 to 399; a=mod(i,200); b=mod(mod(i,200)+floor(i/200),200); y=mod(i*7,13)+i/100; output; end; run;
proc glm data=sp; class a b; model y=a b a*b / ss1; run; quit;

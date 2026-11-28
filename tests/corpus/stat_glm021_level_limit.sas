/* expect-rc: 1
 * STAT-GLM-021 (S154 pp.4161-4163, Computational Resources): an effect may
 * have at most 32,767 levels (GLM indexes levels with signed 16-bit
 * integers). SAS 9.4 prints the heading, Class Level Information (without
 * the Values column when a CLASS variable itself has more than 32,767
 * levels) and the observation counts, then
 * "ERROR: Number of levels for some effects > 32767." and stops the step.
 * Expected listing copied from a SAS 9.4 run of this program (an interactive
 * session, hence NOSYNTAXCHECK here). Invented data.
 */
options nosyntaxcheck nodate nonumber nocenter linesize=160 pagesize=max;
title;
data big; do i=1 to 32768; a=i; y=mod(i*7,13); output; end; run;
proc glm data=big; class a; model y=a; run; quit;
data big2; do a=1 to 182; do b=1 to 182; y=mod(a*7+b,13); output; end; end; run;
proc glm data=big2; class a b; model y=a*b; run; quit;

/* expect-rc: 1
 * STAT-GLM-021 (S154 pp.4161-4163, Computational Resources): an effect may
 * have at most 32,767 levels (GLM indexes levels with signed 16-bit
 * integers; the levels of an interaction are its observed combinations).
 * SAS 9.4 prints the heading, Class Level Information and the observation
 * counts (plus FREQ sums), then
 * "ERROR: Number of levels for some effects > 32767." and stops the step.
 * The Values column is dropped table-wide when one variable's joined values
 * are too long: kept for 6,000 numeric levels (28,892 characters), dropped
 * for 8,000 (38,892) and for 1,000 37-character levels (37,999).
 * Expected listing copied from SAS 9.4 runs of these steps (an interactive
 * session, hence NOSYNTAXCHECK here). Invented data.
 */
options nosyntaxcheck nodate nonumber nocenter linesize=160 pagesize=max;
title;
data big; do i=1 to 32768; a=i; y=mod(i*7,13); output; end; run;
proc glm data=big; class a; model y=a; run; quit;
data big2; do a=1 to 182; do b=1 to 182; y=mod(a*7+b,13); output; end; end; run;
proc glm data=big2; class a b; model y=a*b; run; quit;
data fq; do a=1 to 182; do b=1 to 182; y=mod(a*7+b,13); f=2; output; end; end; run;
proc glm data=fq; class a b; freq f; model y=a b a*b; run; quit;
data wide; do a=1 to 20000; do b=1 to 2; y=mod(a*7+b,13); output; end; end; run;
proc glm data=wide; class a b; model y=a b a*b; run; quit;
data w6000; do a=1 to 6000; do b=1 to 6; y=mod(a*7+b,13); output; end; end; run;
proc glm data=w6000; class a b; model y=a b a*b; run; quit;
data w8000; do a=1 to 8000; do b=1 to 5; y=mod(a*7+b,13); output; end; end; run;
proc glm data=w8000; class a b; model y=a b a*b; run; quit;
data c; length a $40; do i=1 to 1000; a=cats(repeat("x",33),put(i,z4.)); do b=1 to 33; y=mod(i*7+b,13); output; end; end; run;
proc glm data=c; class a b; model y=a b a*b; run; quit;

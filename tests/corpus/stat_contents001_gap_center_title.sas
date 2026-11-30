/* STAT-CONTENTS-001 loud gap: under OPTIONS CENTER a title wider than
 * LINESIZE is not verified against SAS (it may wrap), so the step fails loud
 * instead of printing an uncentred overlong title line.
 * expect-rc: 2 */
options center linesize=64 pagesize=max;
data work.d2; a=1; b='x'; run;
title 'G2 a title that is much wider than the line size of sixty-four columns';
proc contents varnum data=work.d2; ods select position; run;

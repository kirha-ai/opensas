/* STAT-CONTENTS-001 loud gap: under OPTIONS CENTER with no title SAS 9.4M9
 * prints one blank line before the procedure title after a titled page
 * (dev3 probes 2026-11-29) but two between untitled Position pages
 * (stat_glmmod004_layouts, NOCENTER); the CENTER rule is not settled, so the
 * step fails loud.
 * expect-rc: 2 */
options center linesize=81 pagesize=max;
title;
data work.d2; a=1; b='x'; run;
proc contents varnum data=work.d2; ods select position; run;

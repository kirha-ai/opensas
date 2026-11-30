/* expect-rc: 2
 * STAT-PLAN-004: PROC PLAN statements still waiting for a RUN when the
 * program ends are a visible gap (what SAS does with them at the end of a
 * batch job is not verified); the completed first RUN group is listed.
 */
options nosyntaxcheck nodate nonumber nocenter;
title;
proc plan seed=7; factors a=3; run; factors b=3;

/* expect-rc: 2
 * FEAT-base-stat-graphics: CLASS does not shorten the line printer PLOTS
 * panel, and each CLASS variable adds a line above it. Here SAS 9.4M9 breaks
 * the 20-line page inside the 13-row plot; opensas does not paginate
 * procedure output, so the step stops with an error instead of printing a
 * plot SAS would lay out differently. */
options nodate nonumber linesize=96 pagesize=20;
ods graphics off;
data d; g='a';
 do i=1 to 44; x1=mod(i*37,61); output; end;
run;
ods select plots;
title 'one title';
proc univariate data=d plots; class g; var x1; run;

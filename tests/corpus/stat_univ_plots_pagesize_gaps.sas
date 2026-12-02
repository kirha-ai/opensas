/* expect-rc: 2
 * FEAT-base-stat-graphics: line printer PLOTS panels opensas does not lay
 * out. SAS 9.4M9 drops the titles (with a WARNING) when the page leaves the
 * plot fewer than seven rows, and breaks the page inside a plot whose rows
 * and CLASS lines no longer fit; opensas does not paginate procedure output,
 * so each step stops with an error instead of printing a plot SAS would lay
 * out differently. */
options nodate nonumber linesize=96 pagesize=16;
ods graphics off;
data d; b=1; g='a';
 do i=1 to 44; x1=mod(i*37,61); output; end;
run;
ods select plots;
title 'one title'; footnote 'foot one'; footnote2 'foot two';
proc univariate data=d plots; var x1; run;

/* FEAT-base-stat-graphics: the line printer PLOTS panel is fitted to the
 * page. SAS 9.4M9 gives the plot rows what PAGESIZE leaves after five lines
 * of its own, the titles and a blank line (TITLEn counts n lines; no title,
 * no lines), two lines for a BY line (one or two BY variables alike) and the
 * footnotes and a blank line (FOOTNOTEn counts n lines). The plot rows of
 * every panel below are identical to the SAS 9.4M9 listing of the same step
 * (invented data): the same sample is drawn in 13, 12, 8 or 7 rows as
 * titles, BY lines and footnotes take lines from a short page, and CLASS
 * takes none. SAS also starts a new page between the stacked plots of a
 * panel; opensas does not paginate procedure output. */
options nodate nonumber linesize=96 pagesize=20;
ods graphics off;
data d; b=1; c=2; g='a';
 do i=1 to 44; x1=mod(i*37,61); x5=mod(i*11,34)-10; output; end;
run;
title 'one title';
ods select plots; proc univariate data=d plots; var x1; run;
title2 'second title';
ods select plots; proc univariate data=d plots; var x1; run;
title;
ods select plots; proc univariate data=d plots; var x1; run;
title3 'third title only';
ods select plots; proc univariate data=d plots; var x1; run;
title 'one title';
ods select plots; proc univariate data=d plots; by b c; var x1; run;
footnote 'foot one';
ods select plots; proc univariate data=d plots; var x1; run;
footnote3 'foot three';
ods select plots; proc univariate data=d plots; var x1; run;
footnote;
options pagesize=25;
ods select plots; proc univariate data=d plots; var x5; run;
title2 'second title';
ods select plots; proc univariate data=d plots; var x5; run;
title 'one title';
ods select plots; proc univariate data=d plots; class g; var x1; run;
options pagesize=21;
title2 'second title'; footnote 'foot one'; footnote2 'foot two';
ods select plots; proc univariate data=d plots; by b; var x5; run;

/* expect-rc: 1
 * STAT-DISCRIM-001 close-out, Missing Values (p.2664) and CLASS levels:
 * M1: a numeric CLASS variable with a missing value; the observation is
 *     left out of the calibration but classified, in a first row labeled
 *     "." (two WARNINGs).
 * M2: a CLASS level with one observation is analysed (two WARNINGs).
 * Expected listing: SAS 9.4 output (batched run 2026-11-29) of this
 * program, minus the blank line SAS writes at the top of each page
 * (opensas page convention). Invented data.
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
data nums; input g y1 y2 @@; datalines;
1 1 2 1 2 3 1 3 3 1 2 1 2 5 4 2 6 6 2 5 5 2 7 4 3 9 1 3 8 2 3 9 3 3 10 2
;
title 'M1'; data mg; set nums; if _n_ = 1 then g = .; run;
proc discrim data=mg; class g; var y1 y2; run;
title 'M2'; data one; set nums end=e; output; if e then do; g=4; y1=4; y2=4; output; end; run;
proc discrim data=one; class g; var y1 y2; run;

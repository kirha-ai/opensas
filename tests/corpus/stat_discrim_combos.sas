/* expect-rc: 1
 * STAT-DISCRIM-001 close-out 2, combinations settled by SAS 9.4 runs
 * (2026-11-29). Expected listing: SAS output of these statements (two
 * batched runs: O1-O4, then W1), minus the blank line SAS writes at the top
 * of each page (opensas page convention).
 * O1 a one-observation level in one BY group; O2 with WEIGHT; O5 with a
 *    CLASS format (the WARNING names the formatted level).
 * O3 a format on a VAR variable changes nothing. O4 `FORMAT g;` removes an
 *    attached CLASS format.
 * W1 17 quantitative variables. Invented data.
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
proc format; value gf 1='One' 2='Two' 3='Three' 4='Four'; run;
data nums; input g y1 y2 w @@; datalines;
1 1 2 1 1 2 3 2 1 3 3 1 1 2 1 1 2 5 4 1 2 6 6 2 2 5 5 1 2 7 4 1 3 9 1 1 3 8 2 2 3 9 3 1 3 10 2 1
;
data one; set nums end=e; b = 1; output; if e then do; g=4; y1=4; y2=4; output; end; run;
data oneb; set one nums(in=x); if x then b = 2; run;
title 'O1'; proc discrim data=oneb; class g; var y1 y2; by b; run;
title 'O2'; proc discrim data=one; class g; var y1 y2; weight w; run;
title 'O5'; proc discrim data=one; class g; var y1 y2; format g gf.; run;
title 'O3'; proc discrim data=nums; class g; var y1 y2; format y1 5.1 g gf.; run;
title 'O4'; data att; set nums; format g gf.; run;
proc discrim data=att; class g; var y1 y2; format g; run;
title 'W1'; data wide; array z{17} z1-z17; do i = 1 to 60; g = 1 + mod(i, 3);
  do k = 1 to 17; z{k} = round(10*sin(i*k*0.37 + k*k), 0.01) + g*(k=1); end; output; end; drop i k; run;
proc discrim data=wide; class g; var z1-z17; run;

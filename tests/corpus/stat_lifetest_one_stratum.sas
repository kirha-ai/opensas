/* GAP-lifetestmore: PROC LIFETEST with STRATA when the input has a single stratum. The
 * estimates page has no stratum line, the censoring summary keeps its Stratum row without
 * the Total line, the homogeneity tests are omitted with a NOTE, and ODS TRACE names the
 * objects under Lifetest.Stratum1. Covers numeric and character STRATA, two STRATA
 * variables, NOTABLE, BY (one group with one level, one with two), FREQ, WEIGHT, ID, a
 * formatted level and a level left alone by missing values. This was a loud gap.
 * Invented data. Expected output: SAS 9.4 / SAS/STAT 15.4 listing of this exact program.
 */
title;
options nodate nonumber nocenter linesize=132 pagesize=max;
ods graphics off;
data lt;
  length c3 $8;
  do i = 1 to 10;
    t = mod(i*5, 13) + 1; c = (mod(i, 4) = 0); g = 1; c3 = 'yes'; g2 = mod(i,2);
    output;
  end;
  drop i;
run;
title 'S1 one numeric level';
proc lifetest data=lt; time t*c(1); strata g; run;
title 'S2 one char level notable';
proc lifetest data=lt notable; time t*c(1); strata c3; run;
title 'S3 two levels for reference';
proc lifetest data=lt notable; time t*c(1); strata g2; run;
title 'S4 one level two vars';
proc lifetest data=lt notable; time t*c(1); strata g c3; run;
proc format; value gf 1='one' 2='two'; run;
data lt;
  length c3 $8 id $4;
  do i = 1 to 12;
    t = mod(i*5, 13) + 1; c = (mod(i, 4) = 0); g = 1; c3 = 'yes'; b = (i > 6); h = 1 + (b and mod(i,2));
    f = 1 + mod(i, 3); w = 1 + mod(i, 2); id = cats('p', i);
    output;
  end;
  drop i;
run;
title 'L1 BY: one level then two';
proc lifetest data=lt; time t*c(1); strata h; by b; run;
title 'L2 freq';
proc lifetest data=lt; time t*c(1); strata g; freq f; run;
title 'L3 weight';
proc lifetest data=lt; time t*c(1); strata g; weight w; run;
title 'L4 id';
proc lifetest data=lt; time t*c(1); strata c3; id id; run;
title 'L5 formatted';
proc lifetest data=lt; time t*c(1); strata g; format g gf.; run;
proc lifetest data=lt; time t*c(1); strata g; run;
title 'L8 missing level with missing option';
data lm; set lt; if _n_ <= 6 then g = .; run;
proc lifetest data=lm notable; time t*c(1); strata g; run;
proc lifetest data=lm notable; time t*c(1); strata g / missing; run;

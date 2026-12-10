/* BUG-lifetestweightfreq: WEIGHT with FREQ and STRATA. The weighted log-rank and Wilcoxon
 * statistics use freq x weight in the weighted sums and freq in the unweighted counts; in the
 * covariance an observation of frequency f is one term scaled by f x weight. The third step
 * splits a FREQ=2 observation into two FREQ=1 rows, which changes the covariance.
 * Source: S154 / Chapter 77 / FREQ, STRATA, WEIGHT statements and Rank Tests for the
 * Association of Survival Time with Covariates (PDF pp. 5663-5671, 5682).
 * Invented data. Expected output: SAS 9.4 / SAS/STAT 15.4 listing of this exact program,
 * not opensas output.
 */
options nosyntaxcheck obs=max firstobs=1 nodate nonumber nocenter linesize=160 pagesize=max nostimer nofullstimer validvarname=v7 validmemname=compatible locale=en_US;
title; footnote;
ods _all_ close;
ods listing;
ods graphics off;
data wf;
  do i = 1 to 12;
    t = i; c = (mod(i, 5) = 0); g = mod(i, 2); f = 1 + mod(i, 3); w = 1 + mod(i, 4) / 4;
    output;
  end;
  drop i;
run;
title 'two strata';
proc lifetest data=wf;
  time t*c(1); strata g; weight w; freq f;
run;
data w3;
  do i = 1 to 30;
    t = mod(i * 7, 11) + 1; c = (mod(i, 4) = 0); g = mod(i, 3); f = 1 + mod(i, 2); w = 0.5 + mod(i, 5) / 2;
    output;
  end;
  drop i;
run;
title 'three strata, tied times, NOTABLE';
proc lifetest data=w3 notable;
  time t*c(1); strata g; weight w; freq f;
run;
data split;
  set w3;
  if f = 2 and g = 1 then do;
    f = 1; output; output;
  end;
  else output;
run;
title 'FREQ=2 rows of stratum 1 split in two';
proc lifetest data=split notable;
  time t*c(1); strata g; weight w; freq f;
run;

/* GAP-lifetestlimits: product-limit listing of 100 or more observations per stratum.
 * Source: S154 / Chapter 77 / PROC LIFETEST and STRATA statements (PDF pp. 5650-5668).
 * Invented data. Expected output: SAS 9.4 / SAS/STAT 15.4 listing of this exact program,
 * not opensas output. Covers the Number Failed/Left columns at 100 observations, the
 * Freq and ID columns, weighted counts of 100 or more (one decimal) and a Wilcoxon
 * statistic of 1000 or more with a covariance matrix of 1000000 or more.
 */
options nosyntaxcheck obs=max firstobs=1 nodate nonumber nocenter linesize=160 pagesize=max nostimer nofullstimer validvarname=v7 validmemname=compatible locale=en_US;
title; footnote;
ods _all_ close;
ods listing;
ods graphics off;
data big;
do i = 1 to 300;
  t = mod(i * 37, 53) + 1 + mod(i, 5) / 10;
  c = (mod(i, 7) = 0);
  g = mod(i, 2);
  f = 1 + mod(i, 3);
  w = 1 + mod(i, 4) / 4;
  output;
end;
run;
title "plain, 100 observations";
proc lifetest data=big(obs=100);
time t*c(1);
run;
title "two strata of 150";
proc lifetest data=big;
time t*c(1);
strata g;
run;
title "FREQ, 105 observations";
proc lifetest data=big(obs=105);
time t*c(1);
freq f;
run;
title "ID, 101 observations";
proc lifetest data=big(obs=101);
time t*c(1);
id i;
run;
title "WEIGHT, 101 observations";
proc lifetest data=big(obs=101);
time t*c(1);
weight w;
run;

/* GAP-lifetestlimits: product-limit listing of 1000 or more observations.
 * Source: S154 / Chapter 77 / PROC LIFETEST statement (PDF pp. 5650-5662).
 * Invented data. Expected output: SAS 9.4 / SAS/STAT 15.4 listing of this exact program,
 * not opensas output. Covers the 9-wide Number Failed column, the narrowed Freq column and
 * survival, failure and standard error values below 0.001 (six decimals).
 */
options nosyntaxcheck obs=max firstobs=1 nodate nonumber nocenter linesize=160 pagesize=max nostimer nofullstimer validvarname=v7 validmemname=compatible locale=en_US;
title; footnote;
ods _all_ close;
ods listing;
ods graphics off;
data big;
do i = 1 to 1005;
  t = mod(i * 37, 53) + 1 + mod(i, 5) / 10;
  c = (mod(i, 7) = 0);
  f = 1 + mod(i, 3);
  output;
end;
run;
title "plain, 1005 observations";
proc lifetest data=big;
time t*c(1);
run;
title "FREQ, 1005 observations";
proc lifetest data=big;
time t*c(1);
freq f;
run;

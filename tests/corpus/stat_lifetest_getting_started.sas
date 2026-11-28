/* STAT-LIFETEST-002: the guide's Getting Started analysis (PDF pp. 5642-5647):
 * formatted numeric STRATA (format Rx., levels ordered by formatted value),
 * times of 100 or more (3 decimals), rank statistics up to 157 and Wilcoxon
 * covariances above 1000. PLOTS=(survival(atrisk) logsurv) is omitted and ODS
 * graphics is off: graphs belong to STAT-LIFETEST-010.
 * Data: the published rat carcinogen sample printed in the guide.
 * Expected output: SAS 9.4 / SAS/STAT 15.4 listing of this exact program
 * (batched reference run, 2026-11-28), not opensas output.
 */
options nosyntaxcheck obs=max firstobs=1 nodate nonumber nocenter linesize=160 pagesize=max nostimer nofullstimer validvarname=v7 validmemname=compatible locale=en_US;
title; footnote;
ods _all_ close;
ods listing;
ods graphics off;
proc format;
   value Rx 1='Drug X' 0='Placebo';
run;
data exposed;
   input Days Status Treatment Sex $ @@;
   format Treatment Rx.;
   datalines;
179   1   1   F   378    0  1   M
256   1   1   F   355    1  1   M
262   1   1   M   319    1  1   M
256   1   1   F   256    1  1   M
255   1   1   M   171    1  1   F
224   0   1   F   325    1  1   M
225   1   1   F   325    1  1   M
287   1   1   M   217    1  1   F
319   1   1   M   255    1  1   F
264   1   1   M   256    1  1   F
237   0   0   F   291    1  0   M
156   1   0   F   323    1  0   M
270   1   0   M   253    1  0   M
257   1   0   M   206    1  0   F
242   1   0   M   206    1  0   F
157   1   0   F   237    1  0   M
249   1   0   M   211    1  0   F
180   1   0   F   229    1  0   F
226   1   0   F   234    1  0   F
268   0   0   M   209    1  0   F
;
run;
proc lifetest data=Exposed;
   time Days*Status(0);
   strata Treatment;
run;

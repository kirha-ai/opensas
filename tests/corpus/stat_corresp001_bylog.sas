/* STAT-CORRESP-001: BY-group log. Two BY groups of the chapter's published
 * Ph.D. table (S154 ch.41) with OUT=, SHORT and CHI2P: the SAS 9.4 log has no
 * "above message was for the following BY group" NOTE (nothing is logged per
 * group) and reports WORK.RESULTS with 26 observations and 15 variables.
 */
options nodate nonumber nocenter linesize=160 pagesize=max;
data PhD;
input Science $ 1-19 y1973-y1978;
datalines;
Life Sciences       4489 4303 4402 4350 4266 4361
Physical Sciences   4101 3800 3749 3572 3410 3234
Social Sciences     3354 3286 3344 3278 3137 3008
Behavioral Sciences 2444 2587 2749 2878 2960 3049
Engineering         3338 3144 2959 2791 2641 2432
Mathematics         1222 1196 1149 1003 959 959
;
data two; set PhD; do g=1 to 2; output; end; run;
proc sort data=two; by g; run;
ods graphics off;
proc corresp data=two out=Results short chi2p;
by g;
var y1973-y1978;
id Science;
run;

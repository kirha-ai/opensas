/* STAT-SURVEYSELECT-001: STRATA with per-stratum MT seeds, OUTSEED, STRATUMSEED=NONE, RANUNI strata.
 * Invented data; expected listing = SAS 9.4 output of the same steps. */
options nosyntaxcheck nodate nonumber nocenter linesize=160 pagesize=max;
data s; do x=1 to 10; if x<=6 then g='A'; else g='B'; output; end; run;
data t; do k=1 to 4; do x=1 to 3+k; g=k; output; end; end; run;
title 'D'; proc surveyselect data=s method=srs n=(2 3) seed=7 outseed out=o4; strata g; run; proc print data=o4; run;
title 'J'; proc surveyselect data=s method=srs n=(2 3) seed=7 ranuni outseed out=o10; strata g; run; proc print data=o10; run;
title 'P'; proc surveyselect data=t method=srs n=(2 2 2 2) seed=7 outseed out=p1; strata g; run; proc print data=p1; run;
title 'P2'; proc surveyselect data=t method=srs n=(2 2 2 2) seed=123 outseed out=p2; strata g; run; proc print data=p2; run;
title 'R'; proc surveyselect data=t method=srs n=(2 2 2 2) seed=7 stratumseed=none out=p3; strata g; run; proc print data=p3; run;

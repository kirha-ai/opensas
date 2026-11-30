/* STAT-SURVEYSELECT-001: two STRATA variables, scalar SAMPSIZE= and SAMPRATE= per stratum, unstratified OUTSEED, stratified URS.
 * Invented data; expected listing = SAS 9.4 output of the same steps. */
options nosyntaxcheck nodate nonumber nocenter linesize=160 pagesize=max;
data m; do a=1 to 2; do b='X','Y'; do x=1 to 5; output; end; end; end; run;
title 'W1'; proc surveyselect data=m n=2 seed=17 outseed out=w1; strata a b; run; proc print data=w1; run;
title 'W2'; proc surveyselect data=m n=3 seed=17 outseed out=w2; run; proc print data=w2; run;
title 'W3'; proc surveyselect data=m samprate=0.5 seed=17 out=w3; strata a; run; proc print data=w3; run;
title 'W4'; proc surveyselect data=m method=urs n=2 seed=17 out=w4; strata a; run; proc print data=w4; run;

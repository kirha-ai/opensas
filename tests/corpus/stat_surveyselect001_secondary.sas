/* STAT-SURVEYSELECT-001: secondary SAMPSIZE= data sets (_NSIZE_, SampleSize), missing STRATA level, certainty strata, stratified URS.
 * Invented data; expected listing = SAS 9.4 output of the same steps. */
options nosyntaxcheck nodate nonumber nocenter linesize=160 pagesize=max;
data s; length g $1; do x=1 to 10; if x<=2 then g=' '; else if x<=6 then g='A'; else g='B'; output; end; run;
data s2; length g $1; do x=1 to 10; if x<=2 then g='0'; else if x<=6 then g='A'; else g='B'; output; end; run;
data ns2; length g $1; input g $ SampleSize; datalines;
. 1
A 2
B 3
;
data ns3; length g $1; input g $ _nsize_; datalines;
0 1
A 2
B 3
;
title 'V1'; proc surveyselect data=s sampsize=ns2 seed=11 outseed out=v1; strata g; run; proc print data=v1; run;
title 'V2'; proc surveyselect data=s n=(1 2 3) seed=11 outseed out=v2; strata g; run; proc print data=v2; run;
title 'V3'; proc surveyselect data=s2 n=(1 2 3) seed=11 outseed out=v3; strata g; run; proc print data=v3; run;
title 'V4'; proc surveyselect data=s2 n=ns3 seed=11 outseed out=v4; strata g; run; proc print data=v4; run;
title 'V5'; proc surveyselect data=s2 n=(2 2 2) seed=11 outseed out=v5; strata g; run; proc print data=v5; run;
title 'V6'; proc surveyselect data=s2 method=urs n=(2 2 2) seed=11 outseed out=v6; strata g; run; proc print data=v6; run;

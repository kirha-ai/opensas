/* STAT-SURVEYSELECT-001: SRS (Floyd, MT19937 and RANUNI), SAMPRATE=, SELECTALL, URS and OUTHITS, default OUT=.
 * Invented data; expected listing = SAS 9.4 output of the same steps. */
options nosyntaxcheck nodate nonumber nocenter linesize=160 pagesize=max;
data a; do x=1 to 10; output; end; run;
data b; do x=1 to 20; output; end; run;
data s; length g $1; do x=1 to 10; if x<=2 then g=' '; else if x<=6 then g='A'; else g='B'; output; end; run;
title 'A'; proc surveyselect data=a method=srs n=3 seed=1 out=o1; run; proc print data=o1; run;
title 'B'; proc surveyselect data=b method=srs n=7 seed=12345 out=o2; run; proc print data=o2; run;
title 'C'; proc surveyselect data=a method=srs n=3 seed=1 ranuni out=o3; run; proc print data=o3; run;
title 'F'; proc surveyselect data=b method=urs n=6 seed=99 out=o6; run; proc print data=o6; run;
title 'G'; proc surveyselect data=b n=4 seed=5 out=o7; run; proc print data=o7; run;
title 'H'; proc surveyselect data=b samprate=0.3 seed=5 out=o8; run; proc print data=o8; run;
title 'T8'; proc surveyselect data=s n=20 seed=1 selectall out=t8; run; proc print data=t8; run;
title 'T9'; proc surveyselect data=s method=urs n=5 seed=3 outhits out=t9; run; proc print data=t9; run;
title 'T11'; proc surveyselect data=s method=srs n=3 seed=1; run;

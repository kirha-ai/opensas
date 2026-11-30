options nosyntaxcheck obs=max firstobs=1 nodate nonumber nocenter linesize=160 pagesize=max nostimer nofullstimer validvarname=v7 validmemname=compatible locale=en_US;
title; footnote;
ods _all_ close;
ods listing;
ods graphics off;
data d;
input time status g $ f w b;
datalines;
. 1 A 1 1 1
2 . B 1 1 1
. 0 A 1 1 2
;
run;
title 'P1 notable all dropped';
proc lifetest data=d notable; time time*status(0); strata g; run;
title 'P2 by all dropped';
proc lifetest data=d; time time*status(0); by b; run;
title 'P3 freq all dropped';
proc lifetest data=d; time time*status(0); freq f; run;
title 'P4 weight all dropped';
proc lifetest data=d; time time*status(0); weight w; run;
title 'P5 obs=0';
proc lifetest data=d(obs=0); time time*status(0); run;
title 'P6 firstobs beyond';
proc lifetest data=d(firstobs=5); time time*status(0); run;
title 'P7 data omitted';
proc lifetest; time time*status(0); run;

options nosyntaxcheck obs=max firstobs=1 nodate nonumber nocenter linesize=160 pagesize=max nostimer nofullstimer validvarname=v7 validmemname=compatible locale=en_US;
title; footnote;
ods _all_ close;
ods listing;
ods graphics off;
proc format; value Rx 1='Drug X' 0='Placebo'; value idf 1='one' 2='two' 3='three' 4='four' 5='five' 6='six' 7='seven' 8='eight' 9='nine' 10='ten'; run;
data d;
length lid $12;
input time status grp sex $ f id $ nid lid $;
format grp Rx.;
datalines;
1 1 0 F 0.5 a1 1 alpha_long_1
2 0 0 M 1.5 a2 2 beta_long_22
2 1 0 F 2.5 a3 3 gamma_3
4 1 0 M 1 a4 4 delta_44444
5 0 . F 1.25 a5 5 eps
1 0 1 M 2 b1 6 zeta_long_66
3 1 1 . 0.75 b2 7 eta
4 1 1 M 1 b3 8 theta_8
6 0 1 F 2 b4 9 iota_99999
7 1 1 M 1 b5 10 kappa
3 1 . . 1 b6 11 lam
;
run;
title 'A1 strata sex / missing';
proc lifetest data=d; time time*status(0); strata sex / missing; run;
title 'A2 proc missing strata sex';
proc lifetest data=d missing; time time*status(0); strata sex; run;
title 'A3 strata grp / missing notable';
proc lifetest data=d notable; time time*status(0); strata grp / missing; run;
title 'B1 order=data';
proc lifetest data=d notable; time time*status(0); strata grp / order=data; run;
title 'B2 order=freq';
proc lifetest data=d notable; time time*status(0); strata sex / order=freq; run;
title 'C1 freq notrunc';
proc lifetest data=d; time time*status(0); freq f / notruncate; run;
title 'C2 freq notrunc strata';
proc lifetest data=d; time time*status(0); freq f / notruncate; strata sex; run;
title 'D1 numeric id';
proc lifetest data=d; time time*status(0); id nid; run;
title 'D2 long char id';
proc lifetest data=d; time time*status(0); id lid; run;
title 'D3 formatted numeric id';
proc lifetest data=d; time time*status(0); id nid; format nid idf.; run;
title 'D4 two ids';
proc lifetest data=d; time time*status(0); id id nid; run;
title 'D5 id with freq';
proc lifetest data=d; time time*status(0); id id; freq f; run;
title 'D6 weight with freq';
proc lifetest data=d; time time*status(0); weight f; freq nid; run;
title 'E1 missing two strata';
proc lifetest data=d missing; time time*status(0); strata grp sex; run;

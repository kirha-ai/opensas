/* BUG-lifetestlisting: PROC LIFETEST stratum headings and STRATA column widths.
 * Stratum page headings name a STRATA variable by its label (numeric,
 * formatted, character, interval-list and several variables), by its name
 * when the label is blank. A character STRATA column is as wide as the longer
 * of the variable length and the name ($1 named c1: 2, $3: 3, $3 named
 * armgrp: 6, $12: 12, $20: 20), which sets the censoring-summary rule and
 * title centring; its rank-table level column is the length rounded up to a
 * multiple of 8 or the name if longer; covariance matrix columns are 14 wide
 * or the level plus 6. Under a user format a character column takes the
 * format width (longest label) for the rank table and the longest of length,
 * format width and name for the censoring summary.
 * Invented data. Expected output: SAS 9.4 / SAS/STAT 15.4 listing of this exact program,
 * not opensas output.
 */
options nosyntaxcheck obs=max firstobs=1 nodate nonumber nocenter linesize=160 pagesize=max nostimer nofullstimer validvarname=v7 validmemname=compatible locale=en_US;
title; footnote;
ods _all_ close;
ods listing;
ods graphics off;
proc format;
value yn 0='No' 1='Yes';
value $sx 'F'='Female' 'M'='Male';
value $sy 'F'='Female' 'M'='Male' 'X'='Unknown value';
run;
data d;
length c1 $1 c3 $3 c12 $12 c20 $20 armgrp $3 longername $12 treatmentgrp $3 bl $4 s1 $1 s12 $12;
input t s grp c1 $ c3 $ c12 $ c20 $ armgrp $ longername $ treatmentgrp $ groupnumber bl $ s1 $ s12 $ age;
label grp='Group label' c3='Arm' c12='Treatment arm long' armgrp='Arm group' bl=' ' age='Age at entry';
format grp yn.;
datalines;
1 1 0 a AA AAAA A AA a AA 0 aa F F 1
2 0 0 a AA AAAA A AA a AA 0 aa F F 1
3 1 0 a AA AAAA A AA a AA 0 aa F F 5
2 1 1 b BBB BBBBBBBBBBBB BBBBBBBBBBBBBBBBBBBB B b B 1 bb M M 5
4 1 1 b BBB BBBBBBBBBBBB BBBBBBBBBBBBBBBBBBBB B b B 1 bb M M 7
5 0 1 b BBB BBBBBBBBBBBB BBBBBBBBBBBBBBBBBBBB B b B 1 bb M M 7
;
run;
title 'formatted numeric with a label';
proc lifetest data=d; time t*s(0); strata grp; run;
title 'character $3 with a label';
proc lifetest data=d; time t*s(0); strata c3; run;
title 'character $12 with a label';
proc lifetest data=d notable; time t*s(0); strata c12; run;
title 'character $1 named c1';
proc lifetest data=d notable; time t*s(0); strata c1; run;
title 'character $20';
proc lifetest data=d notable; time t*s(0); strata c20; run;
title 'character $12 named longername with short levels';
proc lifetest data=d notable; time t*s(0); strata longername; run;
title 'character $3 named treatmentgrp';
proc lifetest data=d notable; time t*s(0); strata treatmentgrp; run;
title 'numeric named groupnumber';
proc lifetest data=d notable; time t*s(0); strata groupnumber; run;
title 'blank label';
proc lifetest data=d; time t*s(0); strata bl; run;
title 'character $1 under a 13-wide format';
proc lifetest data=d notable; time t*s(0); strata s1; format s1 $sy.; run;
title 'character $12 under a 6-wide format';
proc lifetest data=d notable; time t*s(0); strata s12; format s12 $sx.; run;
title 'interval list with a label';
proc lifetest data=d; time t*s(0); strata age(3,6); run;
title 'several variables with labels';
proc lifetest data=d; time t*s(0); strata grp armgrp; run;

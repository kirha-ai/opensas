/* GAP-sysinfometa: PROC FORMAT SELECT/EXCLUDE restrict CNTLOUT=, and the
   CNTLOUT= rows match SAS 9.4 runs: numeric and picture formats by name,
   then character formats; ranges in start order with OTHER last; FMTNAME
   upper case; TYPE N/C/P; LOW/HIGH/**OTHER** bounds; numeric bounds
   right-aligned; SEXCL/EEXCL flags. */
proc format;
  value agef 1-5='low' 6-high='high';
  value $sexf 'M'='Male' 'F'='Female';
  value agx 1='one';
  value bmi 1='x';
run;
proc format cntlout=c1;
  select agef $sexf;
run;
proc print data=c1; var fmtname start end label type; run;
proc format cntlout=c2;
  exclude agef $sexf;
run;
proc print data=c2; var fmtname start end label type; run;
proc format cntlout=c3;
  select ag:;
run;
proc print data=c3; var fmtname start end label type; run;
proc format;
  value zz 5='five' low-<0='neg' other='oth' 1-4='small';
  value $aa 'b'='B' 'a'='A' other='O';
  value aa 2='two' 1='one';
  picture pp low-high='009.9';
run;
proc format cntlout=c4;
  select zz $aa aa pp;
run;
proc print data=c4; var fmtname start end label type hlo sexcl eexcl; run;
data _null_;
  set c4(obs=1);
  if start = '               1' then put 'numeric START is right-aligned';
run;

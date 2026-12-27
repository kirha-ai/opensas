/* BUG-attriborder (SAS 9.4 runs): a PROC SQL CREATE TABLE column of type DATE
   carries FORMAT=DATE. and INFORMAT=DATE.; an explicit format=/informat=
   modifier replaces only its own half. The DATA step ATTRIB variable order
   (creation order = first appearance, ATTRIB counts) already matches SAS and
   is pinned here too. */
proc sql;
  create table q1 (id num, dt date, d2 date format=yymmdd10., d3 date label='x', n num informat=date9.);
quit;
proc contents data=q1 varnum; run;
data t1; attrib u length=$3 s length=$5 n length=8 label='n' d length=8 format=date9.; d=1; n=2; s='a'; u='b'; run;
data t2; u='b'; attrib d length=8 s length=$5; d=1; s='a'; run;
proc contents data=t1 varnum; run;
proc contents data=t2 varnum; run;

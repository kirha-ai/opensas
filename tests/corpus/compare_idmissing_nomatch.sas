/* GAP-comparemore: &SYSINFO after PROC COMPARE with (1) an ID variable that is
   not in the comparison data set (SAS warns and pairs by observation number;
   with another ID left it still matches on that one), (2) nothing pairing up
   (no ID / ID / BY), (3) an empty base with BY variables missing from COMPARE=.
   Expected values are real SAS 9.4 &SYSINFO results; the WARNING texts
   ("The following 1 ID variables are not in WORK.C: id.", "No matching
   observations were found.", "No observations match on the ID variable
   values.") are log-only and were read from the same runs. */
data b; input id g x; datalines;
1 1 10
2 1 20
3 2 30
;
data c; input g k x; datalines;
2 9 30
1 9 20
1 9 10
;
data b1; input id x y; datalines;
1 10 5
2 20 6
3 30 7
;
data c1; input k x y; datalines;
1 10 5
2 21 6
3 30 8
;
data b2; input id x; datalines;
1 10
2 20
;
data c2; input id x; datalines;
5 10
6 20
;
data e1; id=.; x=.; stop; run;
data e2; id=.; x=.; stop; run;
data c3; input k x; datalines;
1 5
2 6
;
proc compare base=b1 compare=c1 noprint; id id; run;
%let s1=&sysinfo;
proc compare base=b compare=c noprint; id id g; run;
%let s2=&sysinfo;
proc compare base=e1 compare=e2 noprint; run;
%let s3=&sysinfo;
proc compare base=b2 compare=e2 noprint; id id; run;
%let s4=&sysinfo;
proc compare base=b2 compare=c2 noprint; by id; run;
%let s5=&sysinfo;
proc compare base=e1 compare=c3 noprint; by id; run;
%let s6=&sysinfo;
data all;
  length t $24;
  t='id-missing'; si=&s1; output;
  t='id-missing-2'; si=&s2; output;
  t='empty-empty'; si=&s3; output;
  t='no-id-match'; si=&s4; output;
  t='by-no-match'; si=&s5; output;
  t='empty-base-by-missing'; si=&s6; output;
run;
proc print data=all noobs; run;

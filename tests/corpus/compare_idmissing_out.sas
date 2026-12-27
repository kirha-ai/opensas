/* GAP-comparerest: PROC COMPARE OUT= when an ID variable is missing from COMPARE=. The
   output keeps every ID variable in ID statement order; the missing one carries the base
   value on BASE, DIF and PERCENT rows and is missing on COMPARE rows. With no ID variable
   left the observations pair by number. Values from a real SAS 9.4 run (this was a loud
   gap). Invented data. */
options nodate nonumber nocenter linesize=132;
data a; input id g $ x; datalines;
1 a 10
2 a 20
3 b 30
5 b 50
;
data b3; input id x; datalines;
1 10
2 21
3 30
4 40
;
proc compare base=a compare=b3 out=o1 outall noprint; id g id; run;
%put sysinfo=&sysinfo;
proc print data=o1; run;
proc compare base=a compare=b3 out=o2 outbase outcomp outdif noprint; id id g; run;
proc print data=o2; run;
data b4; set b3(drop=id); run;
proc compare base=a compare=b4 out=o3 outall noprint; id id; run;
%put sysinfo=&sysinfo;
proc print data=o3; run;
data n; input id g x; datalines;
1 7 10
2 8 20
;
data n2; set n(drop=g); x=x+1; run;
proc compare base=n compare=n2 out=o4 outall noprint; id g id; run;
proc print data=o4; run;

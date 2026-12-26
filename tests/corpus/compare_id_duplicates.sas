/* GAP-comparerest: PROC COMPARE with an ID statement warns about the first duplicate ID
   value of each data set (base first, then comparison), shows the ID values of that
   observation as name=value with the variable's format, says that further duplicates are
   not reported, and names the BY group. An ID variable missing from COMPARE= shows as
   `name=` for the comparison data set. Log lines and &SYSINFO from a real SAS 9.4 run
   (SAS prints the data set as WORK.A; the line reference in WARNING(...) is the house
   prefix). Invented data. */
data a; input id g $ x; datalines;
1 a 10
2 a 20
2 a 21
3 b 30
4 b 40
;
data b; input id g $ x; datalines;
1 a 10
2 a 20
3 b 31
3 b 32
3 b 33
4 b 40
;
%put ==C1 dup in both, numeric id;
proc compare base=a compare=b noprint; id id; run;
%put sysinfo=&sysinfo;
%put ==C2 dup char+num id;
proc compare base=a compare=b noprint; id g id; run;
%put sysinfo=&sysinfo;
data c; input id d :date9. x; format d date9.; datalines;
1 01JAN2020 1
1 01JAN2020 2
2 02JAN2020 3
;
%put ==C3 formatted id dup both sides;
proc compare base=c compare=c noprint; id id d; run;
%put sysinfo=&sysinfo;
%put ==C4 dup only in compare;
proc compare base=a(where=(x ne 21)) compare=b noprint; id id; run;
%put sysinfo=&sysinfo;
%put ==C5 dup with by;
proc compare base=a compare=b noprint; by g; id id; run;
%put sysinfo=&sysinfo;
%put ==C6 noprint dup;
proc compare base=a compare=b noprint; id id; run;
%put sysinfo=&sysinfo;
data b3; set b(drop=g); run;
%put ==C8 one of two ids missing;
proc compare base=a compare=b3 noprint; id g id; run;
%put sysinfo=&sysinfo;

/* PROC COMPARE data set options on BASE=/COMPARE= and the WHERE statement
   (Procedures Guide, COMPARE, printed p.427; &SYSINFO, OUT= and observation
   numbers from SAS 9.4 runs). Both inputs are read through them: &SYSINFO sees
   the filtered data (label= sets the data set label), the data set summary
   keeps the member's observation count, and _OBS_ of BASE/COMPARE rows and the
   listed observation numbers stay physical. Invented data. */
data items;
  length c $3;
  input x y c $;
  datalines;
1 10 aa
2 20 bb
3 30 cc
4 40 dd
;
data items2; set items; if x=3 then y=31; run;

proc compare base=items(obs=2) compare=items2(obs=2) noprint; run;
%let s=&sysinfo; data _null_; put "&s"; run;
proc compare base=items compare=items2(obs=2) noprint; run;
%let s=&sysinfo; data _null_; put "&s"; run;
proc compare base=items(keep=x y) compare=items(rename=(y=w)) noprint; run;
%let s=&sysinfo; data _null_; put "&s"; run;
proc compare base=items(label='abc') compare=items noprint; run;
%let s=&sysinfo; data _null_; put "&s"; run;
proc compare base=items(firstobs=2) compare=items2(where=(x ne 2)) out=o outall noprint; run;
%let s=&sysinfo; data _null_; put "&s"; run;
proc print data=o; run;
proc compare data=items compare=items2(drop=c); where x>2; run;
%let s=&sysinfo; data _null_; put "&s"; run;

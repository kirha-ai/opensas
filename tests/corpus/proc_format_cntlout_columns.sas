/* BUG-cntloutcolumns: PROC FORMAT CNTLOUT= writes SAS 9.4's full 21-column
   control dataset — names, order, types, lengths and labels as SAS writes
   them, and SAS's values for VALUE (numeric and character), PICTURE
   (PREFIX/MULT/ROUND, DECSEP/DIG3SEP) and nested-format (HLO F) ranges.
   A DATA step reading MIN/MAX/DEFAULT gets SAS's values, never a silent
   missing. CNTLIN= reads the dump back: same decodes, a re-dump compares
   equal, and a redefined format replaces the earlier one. CNTLIN= DEFAULT
   sets the width-less width. Values checked against a SAS 9.4 run. */
proc format cntlout=c;
  value agegrp low-<18='Child' 18-<65='Adult' 65-high='Senior' other='Unknown';
  value $sex 'M'='Male' 'F'='Female' 'A'<-'C'='Range';
  picture pct low-<0='009.9%' (prefix='-' mult=1000) 0-high='009.99%';
  picture big (round) 0-high='000,000';
  value dt low-high=[date9.];
  value longlab 1='A label that is longer than forty characters in all';
run;
proc sql;
  select name, type, length, label from dictionary.columns
  where libname='WORK' and memname='C';
quit;
proc print data=c; var fmtname start end label; run;
proc print data=c;
  var fmtname min max default length fuzz prefix mult fill noedit type sexcl eexcl hlo decsep dig3sep datatype language;
run;
data _null_;
  set c end=last;
  if min > 0 and max >= 40 then n + 1;
  if _n_ = 1 then put min= max= default= length= fuzz= mult= noedit=;
  if last then put n=;
run;
proc format cntlin=c; run;
data _null_;
  a = put(17, agegrp.); b = put(1.234, pct.); d = put(1234.5, big.);
  e = put(0, dt.); f = put('B', $sex.); g = put(99, agegrp.);
  put a= b= d= e= f= g=;
run;
proc format cntlout=c2; run;
proc compare base=c compare=c2; run;
data ctl;
  length fmtname $8 start end $16 label $20;
  fmtname = 'DW'; start = '1'; end = '1'; label = 'abcdefghij'; default = 3; output;
  fmtname = 'DW'; start = '2'; end = '2'; label = 'xy'; output;
run;
proc format cntlin=ctl; run;
data _null_;
  a = put(1, dw.); c = put(2, dw5.);
  put a= c=;
run;

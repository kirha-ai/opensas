/* GH#67 ISS-libref: LIBREF(libref) returns 0 for an assigned libref and 70006
   otherwise. WORK and SASHELP are always assigned (any case); a LIBNAME
   statement assigns from the point it runs, LIBNAME CLEAR deassigns. A name
   longer than 8 characters is truncated to 8 before the lookup; in the DATA
   step a leading blank is part of the name, trailing blanks are not.
   Previously: "function libref() is not supported yet", rc 1.
   (%sysfunc results go through PUT so they land in the listing.) */
data _null_; put "L1=%sysfunc(libref(WORK)) L2=%sysfunc(libref(sashelp)) L3=%sysfunc(libref(SasHelp))"; run;
data _null_; put "B0=%sysfunc(libref(mylib))"; run;
libname mylib "src/testdata" access=readonly;
data _null_; put "L4=%sysfunc(libref(mylib)) L5=%sysfunc(libref(MYLIB))"; run;
data _null_; put "L6=%sysfunc(libref(nosuch)) L7=%sysfunc(libref(toolongname1))"; run;
libname abcdefgh "src/testdata" access=readonly;
data _null_; put "M1=%sysfunc(libref(abcdefgh)) M2=%sysfunc(libref(abcdefghi)) M3=%sysfunc(libref(ABCDEFGHxyz))"; run;
data _null_;
  a = libref('work');
  b = libref('nope');
  c = libref(' WORK ');
  d = libref('');
  e = libref('1bad');
  f = libref('WORK   ');
  g = libref('a b');
  h = libref('abcdefghi');
  i = libref('workworkwork');
  j = libref('mylib');
  put a= b= c= d= e= f= g= h= i= j=;
run;
libname mylib clear;
data _null_; put "L9=%sysfunc(libref(mylib)) K=%sysfunc(libref(abcdefgh))"; run;
data _null_;
  j = libref('mylib');
  put j=;
run;
libname _all_ clear;
data _null_; put "M9=%sysfunc(libref(abcdefgh)) %sysfunc(libref(work)) %sysfunc(libref(sashelp))"; run;

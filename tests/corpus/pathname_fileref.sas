/* BUG-pathnamefileref: PATHNAME() and %SYSFUNC(PATHNAME()) resolve filerefs
   as well as librefs. Without a type a libref wins over a fileref of the same
   name; 'F' (any case) searches filerefs only, 'L' librefs only, any other
   type is the default search. Trailing blanks pad, a leading blank is part of
   the name, a name over 8 characters is truncated to 8 (NOTE). A FILENAME
   TEMP fileref has a usable, non-blank path, also at macro time right after
   its statement; after FILENAME CLEAR the name is blank again. Host paths are
   compared, never printed. Expected values from SAS 9.4. */
%let d = %sysfunc(pathname(work));
filename f1 "&d/pnf_x1.txt";
libname both "&d";
filename both "&d/pnf_both.txt";
filename t temp;
data _null_;
  length p $400;
  p = pathname('f1');        m = (p = "&d/pnf_x1.txt");   put 'f1 default ' m;
  p = pathname('f1', 'F');   m = (p = "&d/pnf_x1.txt");   put 'f1 F ' m;
  p = pathname('f1', 'f');   m = (p = "&d/pnf_x1.txt");   put 'f1 f ' m;
  p = pathname('f1', 'L');   m = (p = ' ');               put 'f1 L blank ' m;
  p = pathname('f1', 'X');   m = (p = "&d/pnf_x1.txt");   put 'f1 X ' m;
  p = pathname('f1   ');     m = (p = "&d/pnf_x1.txt");   put 'f1 trailing ' m;
  p = pathname(' f1');       m = (p = ' ');               put 'f1 leading blank ' m;
  p = pathname('both');      m = (p = "&d");              put 'both default lib ' m;
  p = pathname('both', 'L'); m = (p = "&d");              put 'both L ' m;
  p = pathname('both', 'F'); m = (p = "&d/pnf_both.txt"); put 'both F ' m;
  p = pathname('nope');      m = (p = ' ');               put 'nope blank ' m;
  p = pathname('t');         m = (p ne ' ');              put 't nonblank ' m;
run;
%let mf = %sysfunc(pathname(f1));
%let mb = %sysfunc(pathname(both));
%let mn = %sysfunc(pathname(nope));
%let tp = %sysfunc(pathname(t));
data _null_;
  m = ("&mf" = "&d/pnf_x1.txt"); put 'f1 macro ' m;
  m = ("&mb" = "&d");            put 'both macro lib ' m;
  m = ("&mn" = ' ');            put 'nope macro blank ' m;
  m = (%length(&tp) > 0);        put 't macro nonblank ' m;
run;
data _null_;
  file "&tp";
  put 'written through the TEMP path';
run;
data _null_;
  infile t;
  input;
  put 'read back: ' _infile_;
run;
filename t clear;
%let mc = %sysfunc(pathname(t));
data _null_;
  m = ("&mc" = ' ');
  put 't after clear blank ' m;
run;

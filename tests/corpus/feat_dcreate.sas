/* FEAT-dcreate (GH#140, GH#117): DCREATE(directory-name <, parent-directory>)
   creates ONE directory and returns its full pathname; when it cannot, it
   returns blank and writes nothing to the log (SYSMSG() carries the reason).

   Every expected line is from real SAS 9.4M9 (Linux x64, sasrun), run with the
   current directory moved into WORK by DLGCDIR and the same names:
     - parent ".", parent omitted and parent "" all mean the current
       directory, and the result is an ABSOLUTE pathname under it;
     - an absolute parent returns parent/name;
     - a relative parent ("base/./") resolves against the current directory
       and is normalized ("base/./" returns .../base/inner, no "./");
     - a second call for a directory that now exists returns blank and
       SYSMSG() is "WARNING: <path> already exists in filesystem.";
     - a missing parent returns blank and SYSMSG() is
       "ERROR: Physical file does not exist, <parent>.";
     - neither failure writes an ERROR, WARNING or NOTE to the log;
     - a failed call assigned straight to a variable leaves the variable's
       previous value in place (f="keep"; f=dcreate(...); gives f=keep), while
       inside an expression it is blank (lengthn 0);
     - a variable created by the assignment is $200;
     - %SYSFUNC(DCREATE(...)) returns the same pathname, blank on failure.

   This fixture's .txt is a corpus-assertions spec, so the runner executes it
   in a fresh scratch directory that it deletes afterwards: the directories
   made here are relative to that directory and nothing is left in the tree.
   Pathnames are compared by shape, never printed (they are machine-specific). */
data made;
  length here $200;
  here = dcreate("base");                 /* parent omitted: current directory */
  isabs = (lengthn(here) > lengthn("base") + 1);
  tail = scan(here, -1, "/\");
  seen = fileexist(here);
  put "OMITTED " isabs= tail= seen=;

  p = dcreate("newdir", here);            /* absolute parent */
  under = (substr(p, 1, lengthn(here)) = trim(here) and lengthn(p) = lengthn(here) + 7);
  tail = scan(p, -1, "/\");
  seen = fileexist(p);
  put "ABSOLUTE " under= tail= seen=;

  d = dcreate("dotdir", ".");             /* relative parent "." */
  same = (lengthn(d) = lengthn(here) + 2);
  tail = scan(d, -1, "/\");
  seen = fileexist("dotdir");
  put "DOT " same= tail= seen=;

  r = dcreate("inner", "base/./");        /* relative parent, normalized */
  under = (substr(r, 1, lengthn(here)) = trim(here) and lengthn(r) = lengthn(here) + 6);
  seen = fileexist("base/inner");
  put "RELATIVE " under= seen=;

  b = dcreate("blankdir", "");            /* blank parent: current directory */
  seen = fileexist("blankdir");
  put "BLANK " seen=;

  q = dcreate("newdir", here);            /* already exists */
  lq = lengthn(q);
  m = sysmsg();
  warned = (m =: "WARNING: " and index(m, "newdir already exists in filesystem.") > 0);
  put "EXISTS " lq= warned=;

  x = dcreate("x", "base/nosuch/deeper"); /* missing parent */
  lx = lengthn(x);
  m = sysmsg();
  told = (m =: "ERROR: Physical file does not exist, " and index(m, "deeper.") > 0);
  again = lengthn(sysmsg());              /* SYSMSG is consumed by the read */
  seen = fileexist("base/nosuch");
  put "NOPARENT " lx= told= again= seen=;

  length f $200;
  f = "keep";
  f = dcreate("x", "base/nosuch/deeper"); /* failure keeps the target's value */
  n = lengthn(dcreate("x", "base/nosuch/deeper"));
  put "FAILKEEP " f= n=;
  keep p;
run;
proc contents data=made; run;

%let m1 = %sysfunc(dcreate(macdir, .));
%let m2 = %sysfunc(dcreate(macdir, .));
%let m3 = %sysfunc(dcreate(macdir2));
%let m4 = %sysfunc(dcreate(sub, base/nosuch));
data _null_;
  length m1 m2 m3 m4 $200;
  m1 = symget("m1"); m2 = symget("m2"); m3 = symget("m3"); m4 = symget("m4");
  t1 = scan(m1, -1, "/\"); l2 = lengthn(m2); t3 = scan(m3, -1, "/\"); l4 = lengthn(m4);
  s1 = fileexist("macdir"); s3 = fileexist("macdir2");
  put "SYSFUNC " t1= s1= l2= t3= s3= l4=;
run;

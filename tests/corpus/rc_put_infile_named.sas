/* BUG-pathnamefileref: named output of the input buffer is an error in
   SAS 9.4 — "The _INFILE_ and _FILE_ variables cannot be referenced when
   using named I/O." expect-rc: 1 */
data a;
  infile datalines;
  input;
  put _infile_=;
datalines;
abc
;
run;

/* GAP-appendmsgs: a where= error on DATA= names the file WORK.D (upper case,
   libref-qualified, trailing period). Real SAS: ERROR: Variable zz is not on
   file WORK.D. (SAS Studio also creates an empty BASE= afterwards; batch mode
   skips every later step, D-024, so that is not observable here.)
   expect-rc: 1 */
data d; x=1; y='a'; run;
proc append base=b data=d(where=(zz=1)); run;

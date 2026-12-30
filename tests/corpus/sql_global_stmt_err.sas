/* GAP-sqlglobalstmt, error path: an OPTIONS statement inside PROC SQL that
   names no SAS option is as loud as in open code. SAS 9.4 run: "ERROR 13-12:
   Unrecognized SAS option name BOGUSOPT.", the step ends with the
   stopped-processing NOTE, &SYSERR=1012 and &SYSCC=1012. (SAS still prints the
   SELECT after the bad statement; opensas prints no listing once the step has
   an error.) Invented data (D-011). expect-rc: 1 */
data a; x=1; output; x=2; output; run;
proc sql;
  select x from a where x=1;
  options bogusopt;
  select x from a;
quit;
%put E1 syserr=&syserr syscc=&syscc;

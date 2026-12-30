/* BUG-sqlobsoption, error path: a window whose FIRSTOBS= is past its OBS= is
   an ERROR at the read, as in SAS 9.4M9 ("ERROR: FIRSTOBS option > OBS option
   - no data to read from file WORK.A."); here both come from an OPTIONS
   statement inside the step. OBS=0 is not that error: it reads nothing
   (SAS: n0 is 0). Invented data (D-011). expect-rc: 1 */
data a; do x=1 to 5; output; end; run;
options firstobs=2 obs=0;
proc sql; select count(*) as n0 from a; quit;
options firstobs=1 obs=max;
proc sql;
  select count(*) as n from a;
  options firstobs=4 obs=2;
  select x from a;
quit;
%put E1 syserr=&syserr;
options obs=max firstobs=1;

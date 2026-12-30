/* BUG-sqlobsoption, error path: a FIRSTOBS= data set option past the OBS=
   system option is the same ERROR as two system options (SAS 9.4M9: "ERROR:
   FIRSTOBS option > OBS option - no data to read from file WORK.A.").
   Invented data (D-011). expect-rc: 1 */
data a; do x=1 to 5; output; end; run;
options obs=2;
proc sql; select x from a(firstobs=2); quit;
proc sql; select x from a(firstobs=3); quit;
%put E1 syserr=&syserr;
options obs=max firstobs=1;

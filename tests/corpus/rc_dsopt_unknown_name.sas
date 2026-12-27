/* GAP-appendtexts: a name that is no data set option, on an input data set.
   SAS 9.4M9 run: `ERROR 22-7: Invalid option name ZZZ.` (DATA step SET, DATA statement, PROC PRINT, PROC APPEND DATA= and BASE= alike).
   expect-rc: 1 */
data b; x=1; y=2; run;
data d; x=3; y=4; run;
proc append base=b data=d(zzz=1); run;

/* GAP-appendtexts: OBS= with a value that is not a number, on a PROC DATA= data set.
   SAS 9.4M9 run: `ERROR: Invalid number conversion on ABC.` then `ERROR 23-7: Invalid value for the OBS option.` (the same pair for a DATA step SET and PROC PRINT/SORT).
   expect-rc: 1 */
data b; x=1; y=2; run;
data d; x=3; y=4; run;
proc append base=b data=d(obs=abc); run;

/* GAP-appendtexts: a name that is no data set option, on PROC APPEND BASE=.
   SAS 9.4M9 run: `ERROR 22-7: Invalid option name ZZZ.`
   expect-rc: 1 */
data b; x=1; y=2; run;
data d; x=3; y=4; run;
proc append base=b(zzz=1) data=d; run;

/* GAP-appendtexts: FIRSTOBS=0 (also -1, and OBS=1.5) on an input data set.
   SAS 9.4M9 run: `ERROR 23-7: Invalid value for the FIRSTOBS option.` — the value is not echoed.
   expect-rc: 1 */
data b; x=1; y=2; run;
data d; x=3; y=4; run;
data e; set d(firstobs=0); run;

/* GAP-appendtexts: PROC APPEND with a DATA= data set that does not exist.
   SAS 9.4M9 run: `ERROR: File WORK.NOSUCH.DATA does not exist.`
   expect-rc: 1 */
data b; x=1; y=2; run;
data d; x=3; y=4; run;
proc append base=b data=nosuch; run;

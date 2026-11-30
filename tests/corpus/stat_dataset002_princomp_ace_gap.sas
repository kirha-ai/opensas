/* expect-rc: 2
 * STAT-DATASET-002: PROC PRINCOMP accepts DATA= of TYPE=ACE (S154 ch.98 PROC PRINCOMP DATA=, printed p.7987);
 * the typed read is not implemented, so it must fail visibly (D-009 gap),
 * never analyse the _TYPE_ rows as raw data. SASHELP.IRIS (public data).
 */
proc aceclus data=sashelp.iris p=.02 noprint outstat=s; var SepalLength SepalWidth PetalLength PetalWidth; run;
proc princomp data=s; var SepalLength SepalWidth PetalLength PetalWidth; run;

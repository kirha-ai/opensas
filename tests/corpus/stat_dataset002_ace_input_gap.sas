/* expect-rc: 2
 * STAT-DATASET-002: a TYPE=ACE data set "can be used as input to the ACECLUS
 * procedure to initialize another execution" and to PROC PRINCOMP / FACTOR
 * (S154 Appendix A printed p.10871; ch.98 PROC PRINCOMP DATA=, printed p.7987). Those typed reads are not implemented (ACECLUS,
 * PRINCOMP and FACTOR tickets); ACECLUS must fail visibly (D-009 gap), never
 * analyse the _TYPE_ rows as raw observations. SASHELP.IRIS (public data).
 */
proc aceclus data=sashelp.iris p=.02 noprint outstat=s; var SepalLength SepalWidth PetalLength PetalWidth; run;
proc aceclus data=s p=.02; var SepalLength SepalWidth PetalLength PetalWidth; run;

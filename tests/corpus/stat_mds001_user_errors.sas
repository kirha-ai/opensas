/* expect-rc: 1
 * STAT-MDS-001: documented invalid PROC MDS input is a user error with no
 * listing. Message texts of the SAS 9.4 reference runs: a row count that is
 * not a multiple of the VAR count (p.6386), WEIGHT and VAR counts that differ
 * (p.6395), a character VAR variable, and BY data out of order (p.6393);
 * plus an unknown LEVEL= value, an unknown option, a missing variable and a
 * missing input data set. Published SASHELP.MILEAGES data.
 */
options nosyntaxcheck;
ods graphics off;
proc mds data=sashelp.mileages level=absolute; var atlanta chicago denver; run;
proc mds data=sashelp.mileages level=absolute; var atlanta chicago; weight atlanta; run;
proc mds data=sashelp.mileages level=absolute; var city; run;
data bd; set sashelp.mileages(in=a) sashelp.mileages(in=b); g=2-b; run;
proc mds data=bd level=absolute; by g; run;
proc mds data=sashelp.mileages level=bogus; run;
proc mds data=sashelp.mileages level=absolute bogus; run;
proc mds data=sashelp.mileages level=absolute; var nosuch; run;
proc mds data=nosuch level=absolute; run;
proc mds data=sashelp.mileages level=absolute dimension=0; run;
proc mds data=sashelp.mileages level=absolute gconverge=2; run;

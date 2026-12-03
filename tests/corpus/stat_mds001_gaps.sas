/* expect-rc: 2
 * STAT-MDS-001: valid PROC MDS requests outside the verified scope fail
 * visibly with no listing: the Getting Started step itself (the SAS initial
 * configuration is not established for general data, STAT-MDS-002), NOPHIST,
 * the default LEVEL=ORDINAL, LEVEL=RATIO, COEF=DIAGONAL, DIMENSION=3,
 * SHAPE=SQUARE, FIT=2, a WEIGHT statement, a missing dissimilarity, unequal
 * triangles, two matrices in one group, OUT=, the MATRIX statement and PLOTS=
 * requests. The same step under ODS GRAPHICS also warns that its default plots
 * are missing (D-035, STAT-MDS-008) and then hits the same configuration gap.
 * Published SASHELP.MILEAGES data.
 */
options nosyntaxcheck;
ods graphics off;
proc mds data=sashelp.mileages level=absolute; id city; run;
proc mds data=sashelp.mileages level=absolute nophist; run;
ods graphics on;
proc mds data=sashelp.mileages level=absolute; id city; run;
ods graphics off;
proc mds data=sashelp.mileages; run;
proc mds data=sashelp.mileages level=ratio; run;
proc mds data=sashelp.mileages level=absolute coef=diagonal; run;
proc mds data=sashelp.mileages level=absolute dimension=3; run;
proc mds data=sashelp.mileages level=absolute shape=square; run;
proc mds data=sashelp.mileages level=absolute fit=2; run;
data w; set sashelp.mileages; array w{10} w1-w10; do j=1 to 10; w{j}=1; end; drop j; run;
proc mds data=w level=absolute; var atlanta chicago denver houston losangeles miami newyork sanfrancisco seattle washingtondc; weight w1-w10; run;
data miss; set sashelp.mileages; if _n_=5 then denver=.; run;
proc mds data=miss level=absolute; run;
data up; set sashelp.mileages; if _n_=1 then chicago=600; run;
proc mds data=up level=absolute; run;
proc mds data=sashelp.mileages level=absolute; var atlanta chicago denver houston losangeles; run;
proc mds data=sashelp.mileages level=absolute out=o; run;
proc mds data=sashelp.mileages level=absolute; matrix city; run;
proc mds data=sashelp.mileages level=absolute plots=fit; run;

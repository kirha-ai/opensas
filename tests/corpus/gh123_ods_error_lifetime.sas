/* GH#123: a failing PROC can publish an ODS OUTPUT result before returning.
   With NOSYNTAXCHECK the next PROC publishes it; its rows must outlive the
   failed PROC's scratch arena.
   expect-rc: 2 */
options nosyntaxcheck;
ods output PearsonCorr=pc;
proc corr data=sashelp.class plots=matrix; var height weight; run;
data churn; do i=1 to 20000; y=i; output; end; run;
proc means data=sashelp.class; var age; run;
proc print data=pc; run;

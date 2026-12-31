/* GH#123: SQL ALTER rebuilt live rows in the PROC scratch arena, leaving
   dangling cells for the next step. Read the table after the PROC returns. */
data t; do id=1 to 3; v=id*1.5; output; end; run;
proc sql; alter table t add extra num; quit;
proc print data=t; run;
proc sql; alter table t drop extra; quit;
proc print data=t; run;
proc sql; alter table t add tag $12; quit;
data _null_; set t; put tag=; run;

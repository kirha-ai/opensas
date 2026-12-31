/* GH#123: interactive REG keeps the DATA= member across continuation
   statements. OUTEST= replacing that member must not free it before PRINT. */
data a; set sashelp.class; run;
proc reg data=a outest=a; model weight=height; run;
print; run;
quit;

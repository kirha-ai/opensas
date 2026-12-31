/* GH#123: PROC MEANS/SUMMARY may replace the member they are still reading
   (OUT= same as DATA=). The input's rows, labels and formats must stay alive
   until the step returns, including for a second OUTPUT statement. */
data a; set sashelp.class; label height="Height in"; format weight 8.2; run;
proc means data=a n mean std; class sex; var height weight; output out=a mean=mh mw; run;
proc print data=a; run;

data a; set sashelp.class; label height="Height in"; format weight 8.2; run;
proc means data=a noprint; class sex; var height weight;
  output out=a mean=mh mw; output out=b std=sh sw n=nh nw; run;
proc print data=a; run; proc print data=b; run;

data a; set sashelp.class; label height="Height in"; format weight 8.2; run;
proc summary data=a nway; class sex; var height weight; output out=a mean=mh mw; run;
proc print data=a; run;

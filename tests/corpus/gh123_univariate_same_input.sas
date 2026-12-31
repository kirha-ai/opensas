/* GH#123: UNIVARIATE OUT= same as DATA= must leave the replacement intact for
   a later read, including labels/formats copied from the input. */
data a; set sashelp.class; label height="Height in"; format height 8.2; run;
proc univariate data=a noprint; class sex; var height; output out=a mean=m std=s; run;
proc print data=a; run;

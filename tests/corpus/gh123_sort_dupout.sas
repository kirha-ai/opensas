/* GH#123: SORT with DUPOUT= on a filtered input shares rows with the input.
   NODUPKEY + OUT= same as DATA= must not free those rows before DUPOUT is built. */
data a; set sashelp.class; label name='Student name'; format height 8.2; run;
proc sort data=a(where=(age>11)) out=a nodupkey dupout=dups; by sex; run;
proc print data=dups label; run;

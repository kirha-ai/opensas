/* GH#68: data set label (1) and type (2) of procedure output data sets. SAS 9.4
   writes the default-statistics OUTPUT data set of PROC MEANS / SUMMARY (the
   _STAT_ form) as TYPE=SUMMARY labelled "SUMMARY STATISTICS", and labels a
   PROC FREQ TABLES OUT= data set; a DATA-step or SQL copy has neither, PROC
   SORT OUT= keeps them. The keyword form (mean=) carries neither. Comparing
   an output with its copy must therefore read 3 / 1, never 0. Values are
   those SAS 9.4 reports for this program. */
%macro rec(k);
  %global s_&k;
  %let s_&k=&sysinfo;
%mend;
data a; length s $7; s='abc'; n=1; output; s='b'; n=2; output; run;
proc means data=a noprint; var n; output out=m; run;
data mc; set m; run;
proc compare base=m compare=mc noprint; run; %rec(means_copy)
proc summary data=a; var n; output out=ms; run;
data msc; set ms; run;
proc compare base=ms compare=msc noprint; run; %rec(summary_copy)
proc compare base=m compare=ms noprint; run; %rec(means_vs_summary)
proc means data=a noprint; var n; output out=mk mean=; run;
data mkc; set mk; run;
proc compare base=mk compare=mkc noprint; run; %rec(keyword_copy)
proc sql; create table mq as select * from m; quit;
proc compare base=m compare=mq noprint; run; %rec(means_sql_copy)
proc freq data=a noprint; tables s/out=f; run;
data fc; set f; run;
proc compare base=f compare=fc noprint; run; %rec(freq_copy)
proc sort data=f out=fs; by s; run;
proc compare base=f compare=fs noprint; run; %rec(freq_sort_out)
data _null_;
  put "means_copy &s_means_copy";
  put "summary_copy &s_summary_copy";
  put "means_vs_summary &s_means_vs_summary";
  put "keyword_copy &s_keyword_copy";
  put "means_sql_copy &s_means_sql_copy";
  put "freq_copy &s_freq_copy";
  put "freq_sort_out &s_freq_sort_out";
run;

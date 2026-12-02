/* NOPRINT leaves no page. Real SAS 9.4 prints only "T1" and "END" (the
   DATA step page) for this program: a TITLE is not written for PROC
   UNIVARIATE NOPRINT or PROC MEANS NOPRINT, with or without OUTPUT OUT=.
   opensas used to write the title once per NOPRINT step. */
options nodate nonumber;
data a; do x=1 to 5; g=mod(x,2); output; end; run;
title 'T1';
proc univariate data=a noprint; var x; output out=o mean=m; run;
proc means data=a noprint; var x; output out=o2 mean=m; run;
proc means data=a noprint nway; class g; var x; output out=o3 mean=m; run;
proc summary data=a; var x; output out=o4 mean=m; run;
proc univariate data=a noprint; histogram x / noplot outhistogram=h; run;
footnote 'F1';
proc univariate data=a noprint; var x; output out=o5 mean=m; run;
proc means data=a noprint; var x; output out=o6 mean=m; run;
data _null_; file print; put 'END'; run;

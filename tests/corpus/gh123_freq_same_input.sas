/* GH#123: the first TABLES ... OUT= replaces the input member; the second
   output must still clone the original labels and formats, not freed memory. */
data d; set sashelp.class; label name='Pupil name'; run;
proc freq data=d noprint; tables sex / out=d; tables name / out=e; run;
proc contents data=e; run;

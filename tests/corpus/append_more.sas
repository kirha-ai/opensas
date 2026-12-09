/* PROC APPEND / PROC DATASETS APPEND (SAS 9.4 runs, invented data):
   - FORMAT and LABEL statements apply when the step creates BASE=; an
     existing BASE= keeps its attributes.
   - A BASE= variable absent from DATA= takes missing values (SAS warns
     "Variable y was not found on DATA file.").
   - A WHERE statement after PROC DATASETS APPEND filters DATA=. */
data x;
  length c $1;
  input a b c $;
  datalines;
1 2 z
3 4 y
;
run;
data b0; a=9; b=9; c='q'; y=5; run;
proc append base=nb1 data=x; format a 5.2; label a='Alpha'; run;
proc print data=nb1 label; run;
data eb; set x(obs=1); run;
proc append base=eb data=x; format a 5.2; label a='Alpha'; run;
proc print data=eb label; run;
proc append base=b0 data=x; run;
proc print data=b0; run;
data w1; set x(obs=0); run;
proc datasets lib=work nolist; append base=w1 data=x; where c='z'; quit;
proc print data=w1; run;
proc datasets lib=work nolist; append base=w2 data=x; where c='z'; run; quit;
proc print data=w2; run;

/* Bare $ and :$8. treat a period surrounded by spaces as missing.
   :$CHAR8. preserves the period and any leading blanks. */
data _null_;
  infile datalines dsd truncover;
  length a b c $8;
  input a $ b :$8. c :$char8.;
  put a= $hex16. b= $hex16. c= $hex16.;
  datalines;
.,.,.
 . , . , . ,x
. ,. ,. ,x
". ",". ",". "
.X,.X,.X
;
run;
data _null_;
  infile datalines dlm=',' truncover;
  input a $ b $;
  put a= b=;
  datalines;
 . ,x
. ,y
;
run;

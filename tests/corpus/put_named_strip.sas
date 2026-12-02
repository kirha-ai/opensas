/* BUG-leadingblanks (PUT half): named output writes the formatted value with
   its leading and trailing blanks removed, whatever the format or -L/-R/-C;
   a blank value is one blank. opensas kept the blanks (`y=   2`).
   Expected lines are the SAS 9.4 log (runs of 2026-12-02). */
data _null_;
  length y $10 z $10 e $3;
  y='   2'; z='  ab c'; x=5; e=' '; m=.; w=-3.5; d='01jan2020'd;
  put y=;
  put y= $char10.;
  put y= $10.;
  put y= $char5. '|';
  put z= x=;
  put z= $char10. '|';
  put y=$char10. z=;
  put @5 y= $char10. '|';
  put x= 8. '|';
  put x= z5. '|';
  put x=best12. '|' x= 12.4 '|';
  put w= 10.3 '|';
  put w= comma10.2 '|';
  put x=dollar10.2 '|';
  put y= $quote12. '|';
  put y= $hex8.;
  put (y x) (= $char10. = 8.) '|';
  put e= '|';
  put e= $char5. '|';
  put m= 8.2 '|';
  put d= date9. '|' d= yymmdd10. '|' d= '|';
  put x= 8. -l '|';
  put x= 8. -r '|';
  put y= $char10. -r '|';
  /* unnamed formatted output keeps its field */
  put y $char10. '|';
run;
data _null_;
  length y $10;
  y='   2'; x=5;
  format x 8.3 y $char10.;
  put x= '|' y= '|';
  put x= y=;
run;

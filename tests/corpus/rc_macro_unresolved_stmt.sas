/* expect-rc: 1
   BUG-likepercentname: in program code the %name left in the text is a syntax
   error (SAS 9.4), so the step does not run and nor do the ones after it. */
data _null_; put "before"; run;
data _null_;
  x = %nomac;
  put "ran with x=" x;
run;
data _null_; put "after"; run;

/* GAP-macromisc — a resolved macro-variable value is rescanned for macro
   calls: inside a "..." string a '...' span does not mask them, outside it
   does; a CALL SYMPUT value %name runs. */
%macro mc; MC %mend;
%let v=%nrstr('%mc');
%let w=%nrstr(%mc);
data _null_; call symput('z', '%mc'); run;
data _null_;
  length s $40;
  s = "&v";  put s;
  s = '&v';  put s;
  s = "&w";  put s;
  s = "&z";  put s;
run;

/* A delimited character field read with `$` or $w. loses its leading blanks,
   quoted or not; $CHARw. keeps them. Under DSD the blanks around a quoted
   value, outside the quotes, are not part of it. */
data _null_;
  infile datalines dsd truncover;
  input a $ b :$10. c :$char10. d $;
  put "[" a $char8. "][" b $char8. "][" c $char10. "][" d $char8. "]";
datalines;
"       7","  x","       7",y
   z  ,   z,   z  ,"  ."
  "q"  ,  "  q"  ,  "  q"  ,r
;
data _null_;
  infile datalines dlm=',' truncover;
  input a $ b :$char8.;
  put "[" a $char8. "][" b $char8. "]";
datalines;
   z,   z
;
data _null_;
  infile datalines dsd;
  input a $ b $;
  put a= b=;
datalines;
"x"
y
"p"   
q
"r",
;
data _null_;
  infile datalines dsd truncover;
  length a $3;
  input a b :$2.;
  l = length(a);
  put a= b= l=;
datalines;
"     abcdef","   gh"
;

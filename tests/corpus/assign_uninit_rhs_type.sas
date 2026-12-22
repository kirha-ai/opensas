/* An uninitialised bare variable on the RHS of an assignment to a character
   variable becomes CHARACTER (real SAS: x="" , not the BEST text of a
   numeric missing). A numeric target keeps
   a numeric RHS. Explicit numeric missing still renders BESTw. */
data _null_;
  length x $8;
  x = zz;
  n = qq;
  put x= $quote.  zz= $quote.;
  put n=;
  x = .;  put x= $quote.;
  x = .A; put x= $quote.;
run;

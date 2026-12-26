/* DSD quoting rules, checked on real SAS: single quotes delimit like double
   quotes; a closing quote must be followed by blanks and a delimiter/end, else
   the quotes are literal data (`"ab" x`, `"ab"x`); an unterminated quote does
   not swallow the record; blanks before a value are dropped. */
data _null_;
  infile datalines dsd truncover;
  input a :$12. b :$12. c :$12.;
  put a= $quote. b= $quote. c= $quote.;
datalines;
'ab',x,y
"ab" x,c,d
  lead,  two,z
"un,c,d
next,e,f
"ab"x,c,d
"ab" ,c,d
 "ab",c,d
;
run;
/* a char INFORMAT statement with a $CHARw. spec reads a bare list item */
data _null_;
  infile datalines dsd truncover;
  informat a $char8.;
  input a b :$8.;
  put a= $quote. b= $quote.;
datalines;
 xy,z
;
run;
/* PROC IMPORT follows the same rules */
proc import out=w datafile="tests/corpus/includes/import_dsd_quotes.csv" dbms=csv replace; getnames=yes; run;
data _null_; set w; put n= v= $quote.; run;

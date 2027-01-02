/* Column input of a range that lies wholly past the record still moves the
   input pointer there, so a list read after it finds nothing. The pointer
   used to stay where it was and the list read took the next value from the
   old position (x=defghij, and x=cde under DSD). Expected values: real SAS
   9.4 M9 run of this file. */
filename f temp;
data _null_; file f; put 'abcdefghij'; run;
filename u temp;
data _null_; file u; put 'ab,cde,f'; run;
data _null_; file print; infile f truncover; input a $ 1-3 e $ 20-22 x $; put 'ext ' a= e= x=; run;
data _null_; file print; infile u dsd truncover; input a $ 1-2 e $ 15-16 x $; put 'dsd ' a= e= x=; run;
data _null_;
  file print;
  infile datalines truncover;
  input a $ 1-3 e $ 20-22 x $;
  put 'card ' a= e= x=;
datalines;
abcdefghij
;

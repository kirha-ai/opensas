/* BUG-printsumby: FILE PRINT NOTITLES (alias NOTITLE) writes no title lines
   (statements reference, FILE statement). Checked against SAS 9.4. */
title 'not printed';
data _null_;
  file print notitles;
  put 'first line';
  put 'second line';
run;
data _null_;
  file print notitle;
  x = .b;
  put x e10.;
run;

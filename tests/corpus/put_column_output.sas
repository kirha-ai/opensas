/* GAP-printlayout: PUT column output `var <$> start-end <.decimals>` writes
   the value in columns start..end (numbers right-aligned with .decimals
   decimals, none without; character values left-aligned); `-C` centers a
   formatted field (an odd blank goes right). FILE PRINT output is listing
   output: each DATA step that writes to it, and each `put _page_;`, opens a
   page headed by the current titles, never by the footnotes; NOTITLES drops
   the titles. Expected lines are the SAS 9.4 listing of this program. */
options nodate nonumber;
title 'Column output';
footnote 'not on FILE PRINT pages';
data _null_;
  file print;
  x = 3.14159; y = -2.5; s = 'ab';
  put x 6.3 -l '|';
  put x 6.3 -r '|';
  put x 6.3 -c '|';
  put x 10-17 .2 '|';
  put y 1-8 .1 '|';
  put x 1-8 '|';
  put s $ 3-6 '|';
  put 'second';
  put _page_;
  put 'page two';
run;
data _null_;
  file print;
  put 'another step';
run;
data _null_;
  file print notitles;
  put 'no titles';
run;

/* GAP-reportrest: a spanning header longer than the columns it spans. Real
   SAS 9.4 M9 (SAS Studio) prints these lines (blank lines aside):
   - over ONE column the text is word-wrapped to the column width like a
     column header, left over a character column and right over a numeric
     one (S1, S2, S4, S6, S7, S9, S11, S12); a `-text-` fill pattern that
     long is plain text (S8); a text that fits is unchanged (S10);
   - over several columns it is cut at their width (S13: Elevench),
   - unless the span ends at the last column: then it prints whole from the
     span's first column, past the report's right edge (S3, S5). */
data d;
  input g $ k x y;
  datalines;
a 1 10 1.5
a 2 20 2.5
b 1 30 3.5
b 3 40 4.5
;
options ls=80 nocenter;
title 'S1'; proc report data=d nowd; column ('A much longer spanning header text here' g); run;
title 'S2'; proc report data=d nowd; column ('A much longer spanning header text here' k); run;
title 'S3'; proc report data=d nowd; column ('A much longer spanning header text here' g k); run;
title 'S4'; proc report data=d nowd; column g ('A much longer spanning header text here' k) x; run;
title 'S5'; proc report data=d nowd; column g ('A much longer spanning header text here' k x); run;
title 'S6'; proc report data=d nowd; column ('A much longer spanning header text here' g) k x; run;
title 'S7'; proc report data=d nowd; column g k ('A much longer spanning header text here' x); run;
title 'S8'; proc report data=d nowd; column ('-A much longer spanning header text here-' k) x; run;
title 'S9'; proc report data=d nowd; column ('Twelve chars' k) x; run;
title 'S10'; proc report data=d nowd; column ('Exactly 9' k) x; run;
title 'S11'; proc report data=d nowd; column g ('Ten chars.' k) x; run;
title 'S12'; proc report data=d nowd; column ('Nine char' g) x; run;
title 'S13'; proc report data=d nowd; column ('Elevenchars' g k) x; define g/width=3; define k/width=3;run;

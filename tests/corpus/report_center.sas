/* GAP-reportmore: CENTER on the PROC REPORT statement. Real SAS 9.4 M9 (SAS
   Studio) prints these lines (its blank lines between the titles and the
   report, and its page padding above a footnote, are not modelled):
   - the first column starts at floor((LINESIZE - C) / 2), C the report
     width without the first column's leading spacing; headers, HEADLINE and
     rows move together (LINESIZE 80 and 100, SPACING=4, WIDTH=, a spanning
     header); a report as wide as the line starts in column 1;
   - TITLE and FOOTNOTE lines are centred in the line size too, and NOCENTER
     on the statement puts them flush left even under OPTIONS CENTER;
   - a LINE without a pointer is centred in the C columns, a LINE with a
     pointer keeps its columns;
   - a report without observations prints nothing, not even the title.
   Without the option opensas lays a report out flush left whatever OPTIONS
   CENTER says (SAS centres by default). */
data d;
  input g $ k x y;
  datalines;
a 1 10 1.5
a 2 20 2.5
b 1 30 3.5
b 3 40 4.5
;
options ls=80 nocenter;
title 'First Title';
title2 'A second and longer title line';
proc report data=d nowd center; column g k x y; define g/order; run;
proc report data=d nowd center headline; column g x; define g/group; define x/analysis sum 'Total of X'; run;
options ls=100;
proc report data=d nowd center spacing=4; column g k x y; run;
options ls=80 center;
proc report data=d nowd nocenter; column g k x y; run;
footnote 'A footnote';
proc report data=d nowd center; column g k; define g / width=20; run;
footnote;
options ls=64 nocenter;
proc report data=d nowd center; column g k x y; define g/order width=30; rbreak after / summarize;
  compute after; line 'the end'; line 'the end.'; line @3 'ptr'; endcomp; run;
options ls=80;
proc report data=d nowd center; column g k x; define g/order; rbreak after / summarize;
  compute after; line 'the end'; line 'the end.'; endcomp; run;
title;
proc report data=d nowd center; column ('Span' g k) x; run;
data e; set d; stop; run;
title 'Empty';
proc report data=e nowd center; column g k; run;

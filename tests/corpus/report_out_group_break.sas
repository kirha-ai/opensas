/* GAP-emptyrest: PROC REPORT OUT= for GROUP reports and BREAK/RBREAK
   SUMMARIZE lines (they were loud gaps). Values are those of SAS 9.4M9 runs:
   a GROUP report gives one row per group, the GROUP values never blanked and
   each analysis column its statistic; a break line is a row with the break
   variable's value, the other character columns blank, the statistics, and
   _BREAK_ = the break variable's name; an RBREAK line has every character
   column blank and _BREAK_ = _RBREAK_; BEFORE lines come first. */
options nodate nonumber ls=100;
data a; input g $ h $ x y; label x='The X'; datalines;
b u 2 5
a u 1 4
a v 3 6
a v 7 1
;
run;
%macro show(d); proc print data=&d; run; %mend;
title 'G1 group'; proc report data=a nowd out=o1; column g x y; define g / group; run;
%show(o1)
title 'G2 two groups mean'; proc report data=a nowd out=o2; column g h x y; define g / group; define h / group; define y / analysis mean; run;
%show(o2)
title 'G3 group + break after + rbreak'; proc report data=a nowd out=o3; column g h x y; define g / group; define h / group; break after g / summarize; rbreak after / summarize; run;
proc contents data=o3 varnum; run;
%show(o3)
title 'G4 order + break before + rbreak before'; proc report data=a nowd out=o4; column g h x y; define g / order; define h / display; break before g / summarize; rbreak before / summarize; run;
%show(o4)
title 'G5 detail rbreak after'; proc report data=a nowd out=o5; column g x y; rbreak after / summarize; run;
%show(o5)
title 'G6 group with a display column'; proc report data=a nowd out=o6; column g h x; define g / group; run;
%show(o6)

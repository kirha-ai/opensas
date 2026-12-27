/* GAP-reportmore: a PROC REPORT that is refused as unsupported leaves no
   TITLE lines in the listing (they used to print before the loud error, the
   top of a report that never came). PANELS= is valid SAS that opensas does
   not lay out. The step before it still prints.
   expect-rc: 2 */
data d; g='a'; x=1; run;
title 'Shown';
proc report data=d nowd; column g x; run;
title 'Never shown';
proc report data=d nowd panels=2; column g x; run;

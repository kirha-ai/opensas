/* GAP-reportlayoutrest (SAS 9.4 runs): ORDER=FREQ/DATA on a GROUP/ORDER variable that is not the leftmost, and ORDER=DATA DESCENDING. The level rank is over the whole data set, so the levels of h come in the same order under every g. */
data d; input g $ h $ n x; datalines;
b y 1 10
a x 2 20
b x 3 30
a y 4 40
c x 5 50
b x 6 60
c z 7 70
;
run;
title 'F1 freq desc nonleftmost';
proc report data=d; column g h n; define g/group; define h/group order=freq descending; define n/sum; run;
title 'F2 data desc nonleftmost';
proc report data=d; column g h n; define g/group; define h/group order=data descending; define n/sum; run;
title 'F3 order usage freq nonleftmost';
proc report data=d; column g h n; define g/order; define h/order order=freq; define n/display; run;
title 'F4 data order nonleftmost both data';
proc report data=d; column g h n; define g/group order=data; define h/group order=data; define n/sum; run;
title 'F5 order=data desc left';
proc report data=d; column g n; define g/order order=data descending; define n/display; run;
title 'F6 freq group leftmost desc';
proc report data=d; column h g n; define h/group order=freq descending; define g/group order=freq; define n/sum; run;

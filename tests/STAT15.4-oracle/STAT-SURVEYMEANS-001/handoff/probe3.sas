options nodate nonumber nocenter linesize=160 pagesize=max;
data a;
input g $ k y;
datalines;
a 1 3
b 2 4
. 1 5
a 1 6
b 2 2
;
title 'R1 missing in some categorical';
proc surveymeans data=a; var g k; class k; run;
title 'R2 missing in some categorical with numeric';
proc surveymeans data=a; var y k g; class k; run;
title 'R3 label statement';
proc surveymeans data=a; var y k; class k; label y='Spend amount' k='Kind'; run;
data b; set a; label y='Old label'; run;
title 'R4 label statement overrides';
proc surveymeans data=b; var y; label y='New label'; run;
title 'R5 attrib statement';
proc surveymeans data=b; var y; attrib y label='Attr label'; run;

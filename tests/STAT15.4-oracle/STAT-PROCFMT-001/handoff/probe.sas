proc format; value $g 'a'='Alpha' 'b'='Beta'; value fz 1-10='low' other='high'; run;
data d; input g $ k y; datalines;
a 1234.567 1
b 1234.567 2
a 5 3
b 12.5 4
;
proc means data=d n mean; class k; var y; format k comma8.2; run;
proc means data=d n mean; class k; var y; format k z10.2; run;
proc means data=d n mean; class k; var y; format k dollar10.2; run;
proc freq data=d; tables k g; format k comma9.1 g $g.; run;
proc freq data=d; tables k*g / list; format k fz. g $g.; run;
proc freq data=d; tables k y; format k y z10.2; run;

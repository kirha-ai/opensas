/* GAP-meanslisting: the PROC MEANS listing layout. Statistic columns 12
 * wide with magnitude-dependent decimals (MAXDEC= fixes them), integer counts
 * as wide as the observation count (12 under FREQ), t Value 7.2 and
 * Pr > |t| under an 8-wide header, `.` at the decimal point; headers that
 * wrap (Coeff of / Variation, Lower 95% / CL for Mean, CLASS labels word by
 * word); CLASS tables with N Obs, a blank line between levels, repeated outer
 * levels left blank, one table with Variable and Label columns for several
 * variables; gutters of 4, 3 or 2 blanks and panels at LINESIZE=80 and 86;
 * CENTER blocks, centred titles and dashed BY lines at LINESIZE=132.
 * Invented data. Expected output: SAS 9.4 listing of this exact program,
 * not opensas output.
 */
options nosyntaxcheck obs=max firstobs=1 nodate nonumber nocenter linesize=120 pagesize=max nostimer nofullstimer validvarname=v7 validmemname=compatible locale=en_US;
title; footnote;
ods _all_ close;
ods listing;
ods graphics off;
data mags;
  m0=4.2002468;
  m1=0.001234;
  m2=-123.3;
  m3=999.99999999;
  m4=1234.56789;
  m5=123456.7;
  m6=-12345678.91;
  m7=99999999.995;
  m8=123456789.1;
  m9=123456789012;
  m10=1234567890123;
  m11=0.0001234;
  m12=0.00099999999;
  m13=1.234e-06;
  m14=0;
  m15=-0.5;
run;
proc means data=mags mean;
  var m0 m1 m2 m3 m4 m5 m6 m7 m8 m9 m10 m11 m12 m13 m14 m15;
run;
proc format;
  value $gf 'a'='Group A long' 'b'='B';
run;
data d;
  length g $1 s $2;
  input g $ s $ h x y f;
  label y='Y label' s='A long label text here' h='Numeric class with a long label';
  datalines;
a ax 1 1.5 10 3
a ax 2 2.25 . 2
b bx 1 . 30 1
b bx 2 4.75 40 5
b ax 1 5 50 1
a bx 2 3 20 2
;
run;
proc means data=d;
  var x;
run;
proc means data=d n nmiss mean std stderr cv t probt clm;
  var x;
run;
proc means data=d n mean;
  var x y;
run;
proc means data=d n mean std t probt maxdec=2;
  class g;
  var x;
run;
proc means data=d n nmiss mean;
  class g;
  freq f;
  var x;
run;
proc means data=d n mean;
  class s;
  var x;
run;
proc means data=d n mean;
  class h;
  var x;
run;
proc means data=d n mean;
  class g h;
  var x y;
run;
proc means data=d nonobs n mean;
  class g;
  var x y;
  format g $gf.;
run;
options linesize=80;
proc means data=d n nmiss mean std min max sum var stderr cv range css uss median q1 q3 p10 t probt lclm uclm;
  var x;
run;
proc means data=d n nmiss mean std min max sum var stderr cv;
  class g;
  var x y;
run;
options linesize=86;
proc means data=d n nmiss mean std min max sum var stderr cv;
  var x;
run;
options center linesize=132;
title 'Centred MEANS listing';
proc sort data=d out=sd;
  by g;
run;
proc means data=sd n mean;
  by g;
  class h;
  types () h;
  var x;
run;

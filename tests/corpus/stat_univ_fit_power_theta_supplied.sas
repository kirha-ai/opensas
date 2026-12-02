/* Power function fits with a supplied threshold and an estimated scale:
   SAS 9.4 M9 runs the beta iteration with the second shape held at one
   (src/stat/univ_beta_threshold.zig header, "Power function").
   a: interior estimate far above the sample range (Sigma 10036.44); the
      earlier rule put the scale on the range (4562.679).
   b: no four-moment solution, shape estimated (Sigma 2.703099,
      Alpha 0.438498); the earlier rule printed no curve.
   c: SAS prints no curve; the earlier rule printed one.
   Invented data. */
options nodate nonumber linesize=120 pagesize=max nostimer nofullstimer;
data a;
  input x @@;
  datalines;
-1822.331 -620.3201 -566.5875 -116.9695 92.82596 167.9305 185.495 292.586 2740.346
;
run;

ods select ParameterEstimates;
proc univariate data=a;
  var x;
  histogram x / power(theta=-1822.332 sigma=est alpha=0.7) noplot;
run;

data b;
  input x @@;
  datalines;
0.1568019 0.1820704 0.5412099 0.8099301 2.71535 2.842756 2.857901
;
run;

ods select ParameterEstimates;
proc univariate data=b;
  var x;
  histogram x / power(theta=0.1558019 sigma=est) noplot;
run;

data c;
  input x @@;
  datalines;
62.0241 116.9341 125.8339 131.3804 154.0841 172.7188 226.3914
;
run;

ods select ParameterEstimates;
proc univariate data=c;
  var x;
  histogram x / power(theta=62.0231 sigma=est alpha=1.5) noplot;
run;

data _null_;
  file print;
  put 'step after the omitted curve';
run;

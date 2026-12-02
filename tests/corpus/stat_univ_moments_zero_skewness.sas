/* A skewness that is zero up to rounding error prints 0, as SAS 9.4M9 prints
 * it for the values 1 to 12 ("Skewness 0  Kurtosis -1.2"), never -0. */
options nodate nonumber;
data d; do x=1 to 12; output; end; run;
ods select moments;
proc univariate data=d; var x; run;

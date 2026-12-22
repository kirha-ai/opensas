/* GH#68: a character length opensas has not recorded never reads as "equal".
   P is created by put(x, fract.), a width opensas does not record, so its length
   is not on the data set. SAS 9.4 reports &SYSINFO 0 for this program (the two
   lengths are equal; P has length 10). opensas cannot tell, so it still runs the comparison and
   prints the listing, says which lengths are unknown, and SETS bit 16: the
   mask may read higher than SAS's, never lower. With a VAR statement SAS
   reports no attribute bits, so the value is exact there (0). The 16 below is
   therefore opensas's deliberate over-report, not a SAS value. */
data a; x=1; p=put(x, fract.); run;
data b; set a; run;
proc compare base=a compare=b noprint; var x p; run;
%let s_var=&sysinfo;
proc compare base=a compare=b noprint; run;
%let s_novar=&sysinfo;
data _null_;
  put "with VAR &s_var";
  put "without VAR &s_novar";
run;
proc compare base=a compare=b; run;

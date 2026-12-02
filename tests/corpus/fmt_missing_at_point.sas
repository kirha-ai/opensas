/* GAP-missingalign: a missing value under a format with decimals sits where
   the decimal point would be (`put m 12.8` is `   .        `), in w.d, COMMA,
   DOLLAR, Z, PVALUE and their relatives, for special missings and the
   OPTIONS MISSING= character too; PERCENT keeps two more columns. Without
   decimals, and under BEST, E, date and time formats, it is right-justified.
   PROC PRINT places it under the decimal point of the column as well.
   opensas right-justified all of them.
   Expected lines are SAS 9.4 M9 output (runs of 2026-12-02); the PROC PRINT
   column spacing is opensas's own listing layout. */
data _null_; m=.; a=.a; u=._;
 put '01[' m 8. '][' m 8.2 '][' m 12.8 '][' m 5.3 '][' m 3.2 '][' m 2.1 '][' m 1. '][' m 10.1 '][' m 4.3 ']';
 put '02[' m comma10.2 '][' m comma10. '][' m comma6.3 '][' m dollar10.2 '][' m dollar8. '][' m dollar12.4 ']';
 put '03[' m z8.2 '][' m z5. '][' m z10.4 '][' m pvalue6.4 '][' m pvalue8.2 '][' m pvalue5. '][' m pvalue. ']';
 put '04[' m best8. '][' m best12. '][' m e10. '][' m e12.3 '][' m percent8.2 '][' m percent8. ']';
 put '05[' m date9. '][' m yymmdd10. '][' m time8. '][' m time11.2 '][' m datetime20. '][' m mmddyy10. ']';
 put '06[' a 8.2 '][' u 8.2 '][' a comma10.2 '][' a z8.2 '][' a best8. '][' a pvalue6.4 '][' a dollar10.2 '][' a percent8.2 ']';
 put '07[' m commax10.2 '][' m dollarx10.2 '][' m negparen10.2 '][' m nlnum10.2 '][' m f8.2 '][' m 8.0 '][' m 15.10 ']';
 put '09[' m 8.2 -l '][' m 8.2 -r '][' m euro10.2 '][' m 6.5 '][' m 7.6 ']';
run;
options missing='*';
data _null_; m=.; put '11[' m 8.2 '][' m comma10.2 '][' m 8. '][' m best8. '][' m z8.2 ']'; run;
options missing='.';
data _null_; m=.; length s $12; s=put(m,8.2); t=put(m,comma12.3); put '13[' s $char12. '][' t $char12. ']'; x=cats('<',put(m,8.2),'>'); put x; run;
data t; x=1.5; y=0.111111111; z=10; output; x=.; y=.; z=.; output; x=2.25; y=3; z=.a; output; run;
proc print data=t; run;
data _null_; set t; put x 8.3 y 12.6 z 6. '|' x best8. y best12. '|'; run;

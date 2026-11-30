/* A double stored just below a decimal tie rounds UP in w.d, COMMA, Z and BEST,
   and the nearest double to a tie always does (real SAS 9.4 M9; this reverses
   BUG-wdroundtie, which printed 2.67 for put(2.675,8.2)). The tolerance is
   (4/3)*2**-52 of the rounded magnitude: two ulps below 1536.5 still rounds up,
   two ulps below 1535.5 does not. HEX16. reads the floating-point bits. Every
   line of the expected output is real SAS 9.4 M9 output. */
data _null_;
  do x = 2.675, 0.015, 0.045, 0.075, 1.045, 1.005, -2.675;
    put x 8.2 +1 x comma12.2 +1 x z8.2 +1 x best4.;
  end;
  do x = 0.15, 0.35, 0.85, 0.95, -0.15;
    put x 8.1;
  end;
  x = 1.0005; put x 10.3;
  x = 2.5; put x 8.;
  x = -2.5; put x 8.;
  x = 0.125; put x 8.2;
  /* a corrected sum of squares: one ulp below 46.69674375 */
  css = 96.6463 - 28.27**2/16;
  put css hex16. +1 css best10. +1 css 12.7;
run;
data _null_;
  input label $ h :$16.;
  x = input(h, hex16.);
  put label $9. x 8. +1 x best12.;
  datalines;
1536.5-2 409801FFFFFFFFFE
1535.5-2 4097FDFFFFFFFFFE
1535.5-1 4097FDFFFFFFFFFF
1536.5-3 409801FFFFFFFFFD
0.5-5    3FDFFFFFFFFFFFFB
0.5-6    3FDFFFFFFFFFFFFA
;
run;

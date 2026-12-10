/* BUG-bestwidthless — a width-less numeric format renders at its SAS default
   width: BEST. is BEST12. (right-justified in 12 columns), NLNUM. NLNUM6.,
   BINARY. BINARY8., ROMAN. ROMAN6. (left-justified). Also MMSS rounding,
   NEGPAREN's COMMAw.d fallback, and the PERCENTN/NUMX/SSN formats. The PUT
   function trims a ROMAN or NLDATE result; PUTN and the PUT statement keep
   the field. PROC PRINT sizes a width-less BEST. column to its values. */
data a;
  x=1234.5678; y=-0.25; z=7; t=3725.5; n=-1234.5; s=123456789; d='15MAR2020'd;
  format x best.;
run;
data _null_;
  set a;
  length c $40;
  put 'best   [' x best. ']';
  put 'list   ' x best. 'end';
  put 'nlnum  [' x nlnum. ']';
  put 'binary [' z binary. ']';
  put 'roman  [' z roman. ']';
  put 'mmss   [' t mmss. '][' t mmss8.1 ']';
  put 'negp   [' x negparen. '][' n negparen. '][' n negparen9.2 ']';
  put 'pctn   [' y percentn. '][' y percentn8.2 ']';
  put 'numx   [' x numx. '][' x numx10.2 ']';
  put 'ssn    [' s ssn. ']';
  c = quote(put(x,best.));  put 'put()  ' c;
  l1 = lengthc(put(z,roman6.)); l2 = lengthc(putn(z,'roman6.')); l3 = lengthc(put(d,nldate20.));
  put 'len    ' l1 l2 l3;
run;
proc print data=a; var x; run;

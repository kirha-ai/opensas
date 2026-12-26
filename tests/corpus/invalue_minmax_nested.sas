/* GAP-missingrest: INVALUE MIN=/MAX=, a [informat] result, and touching
   missing ranges in VALUE. Every PUT line is real SAS 9.4 M9 (SAS Studio):
   - the DEFAULT width is the longest key raised to MIN= (mn reads 3); MAX=
     below the longest key does not shorten it (mx reads 6); DEFAULT= wins;
   - `other=[date9.]` hands the field to DATE9. (15MAR2021 is 22354; text it
     cannot read is invalid data); `0-high=[comma10.]` reads a field that is
     a number in the range with COMMA10. (a field with a comma is no number
     for the range lookup and falls to OTHER);
   - `.A-.C` then `.C-.E` is legal and .C belongs to the first range; with
     `.A-<.C` it belongs to the second. */
proc format;
  invalue mm (min=2 max=6) 'a'=1 'abcd'=4 other=_same_;
  invalue mn (min=3) 'a'=1 other=_same_;
  invalue mx (max=3) 'abcdef'=1 other=_same_;
  invalue md (min=2 max=6 default=4) 'a'=1 other=_same_;
  invalue dt 'na'=. other=[date9.];
  invalue cm 0-high=[comma10.] other=_error_;
  value ve .A-.C='ac' .C-.E='ce';
  value vf .A-<.C='ac' .C-.E='ce';
run;
data _null_;
  a1=input('1234567',mm.); a2=input('1234567',mm6.); a3=input('1234567',mm2.); a4=input('abcd',mm4.);
  b1=input('1234567',mn.); b2=input('1234567',mn3.);
  c1=input('1234567',mx.); c2=input('1234567',mx3.); c3=input('abcdef',mx.);
  e1=input('1234567',md.);
  put (a1-a4) (=) (b1-b2) (=) (c1-c3) (=) e1=;
  d1=input('na',dt.); d2=input('15MAR2021',dt.); d3=input('15MAR2021',dt9.); d4=input('junk',dt9.); put d1= d2= d3= d4= _error_=;
  _error_=0;
  m1=input('1,234',cm.); m2=input('1,234',cm10.); m3=input('abc',cm10.); m4=input('500',cm.); put m1= m2= m3= m4= _error_=;
  _error_=0;
  x=put(.C, ve.); y=put(.C, vf.); put x= y=;
run;
data t;
  input d : dt. n : cm.;
  datalines;
15MAR2021 500
na 7
;
proc print data=t; run;

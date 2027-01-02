/* BUG-inputqqleak (GH#137): `?` and `??` silence the invalid-data NOTE for a
   value with an EMBEDDED BLANK too. That NOTE is printed by the numeric reader
   itself and used to leak through both modifiers; a value without a blank
   ('abc') was already silent. Real SAS 9.4M9 (UTF-8 session, 2027-01-02):
     input(a, ?? best32.) / missing(input(...)) / array element : no NOTE, _ERROR_=0
     input(a, ? best32.)                                        : no NOTE, _ERROR_=1
     input x ? 5.;  input x ?? 5.;  on the record `1 2 3`       : no NOTE
   Without a modifier SAS does note (its wording differs from the house text:
   "Invalid argument to function INPUT at line L column C." for the function,
   "Invalid data for x in line L 1-5." for the statement); that case is pinned
   by informat_blank and input_informat, and once here so the gate is shown not
   to outlive a modified read. */
data _null_;
  length a $40;
  a = 'House of Commons';
  x1 = input(a, ?? best32.);          put 'scalar ?? ' x1= _error_=;
  m  = missing(input(a, ?? best32.)); put 'in missing() ' m= _error_=;
  array t{*} a;
  x3 = input(t{1}, ?? best32.);       put 'array elem ?? ' x3= _error_=;
  if lengthn(t{1}) > 32 or missing(input(t{1}, ?? best32.)) then put 'cond true ' _error_=;
  x4 = input(a, ? best32.);           put 'single ? ' x4= _error_=;
  _error_ = 0;
  x5 = input('1 2 3', ?? 5.);         put 'w.d ?? ' x5= _error_=;
  x6 = input('1 2 3', 5.);            put 'no modifier ' x6= _error_=;
  _error_ = 0;
run;

data b;
  input x ? 5.;
  put 'stmt ? ' x= _error_=;
  _error_ = 0;
  datalines;
1 2 3
;

data c;
  input x ?? 5.;
  put 'stmt ?? ' x= _error_=;
  datalines;
1 2 3
;

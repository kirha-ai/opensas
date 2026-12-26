/* GAP-missingmore: a numeric missing RANGE as a PROC FORMAT VALUE key. Real
   SAS 9.4 M9 (SAS Studio) prints exactly these lines: the missings sort
   ._ < . < .A < ... < .Z, so `.-.Z` leaves ._ out (it prints as _), `._-<.B`
   holds ._ . and .A, and `.<-.B` holds .A and .B. A missing range never
   holds a number, and a single missing key beside one still works. */
proc format;
  value mr .-.Z='miss' low-high='ok';
  value mb ._-.C='early' .D-.Z='late' other='num';
  value me ._-<.B='ub' other='o';
  value mf .<-.B='ub' other='o';
  value mg .A-.C='ac' .='dot' 1-5='n';
run;
data _null_;
  array v{8} _temporary_ (., ._, .A, .B, .C, .D, .Z, 5);
  length s $8;
  do i=1 to 8;
    x=v{i};
    s=put(x,best3.);
    a=put(x,mr.); b=put(x,mb.); e=put(x,me.); f=put(x,mf.); g=put(x,mg.);
    put s= a= b= e= f= g=;
  end;
run;

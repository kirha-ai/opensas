/* GAP-sqlputvlength (SAS 9.4 runs):
   - PROC SQL accepts put(v,$.) and returns v itself (length kept; a numeric
     argument stays numeric);
   - a CASE without ELSE whose arms are a character column or a character
     expression is character even when the first row matches nothing, and an
     empty character scalar subquery is a blank character value;
   - width-less F/Z (1), E (12), HEX (8) and WORDS (10) defaults;
   - VLENGTH of a variable created by a computed assignment is its data-set
     length. */
data t;
  length c $5 d $12;
  input c $ d $ x;
  datalines;
ab abcdefghijk 1
xyz q 5
;
run;
proc sql;
  create table o as
    select put(c,$.) as p, put(d,$.) as q, put(c||d,$.) as r, put(x,$.) as u,
           case when x=5 then c end as v1,
           case when x=5 then trim(c)||'z' end as v2,
           case when x=5 then upcase(c) end as v3,
           case when x=99 then c end as v4,
           (select c from t where x=99) as e
    from t;
quit;
proc contents data=o noprint out=oc; run;
proc print data=oc noobs; var name type length; run;
proc print data=o; run;
data _null_;
  length s $20;
  s=put(1.5,f.);   put 'f.     [' s +(-1) ']';
  s=put(12,f.);    put 'f. 12  [' s +(-1) ']';
  s=put(1.5,z.);   put 'z.     [' s +(-1) ']';
  s=put(1.5,hex.); put 'hex.   [' s +(-1) ']';
  s=put(-1,hex.);  put 'hex. -1[' s +(-1) ']';
  x=1.5;  put 'e.     [' x e. ']';
  x=-1.5; put 'e7. neg[' x e7. ']';
  x=1.5;  put 'e7. pos[' x e7. ']';
  x=1234; put 'words. [' x words. ']';
  x=1.999; put 'words30[' x words30. ']';
  x=10.1; put 'words25[' x words25. ']';
run;
data v;
  length c $10;
  c='ab';
  y=c||'x';
  z=substr(c,1,2);
  u=upcase(c);
  lz=vlength(z); lu=vlength(u); ly=vlength(y);
  put lz= lu= ly=;
run;

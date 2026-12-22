/* GAP-numtocharmacro — pins what opensas does where a macro function hands
   back half of a quoted pair. Real SAS 9.4 M9 (SAS Studio), one program per
   case:
   - %qscan(%str('a b'),1) is the masked text 'a, length 2: same here.
   - %scan(%str('a b'),1) and %scan(%str("x y"),1) return the UNMASKED 'a /
     "x. In SAS that quote opens a string which swallows the rest of the
     program: nothing after the %LET prints (`%put D=[%scan(...)];` echoes
     the following statements as text; the "x form ends in "ERROR: Open code
     statement recursion detected."). There is no usable value 'a in SAS
     either. opensas reports its loud "Unbalanced quotation mark" ERROR and
     the reference resolves to nothing (BUG-macrounbalancedquote, by ruling).
   - `if &v='abc'` where &v is the masked text 'abc' fails the step in both.
     SAS: ERROR 180-322 + 386-185 + 200-322 and &SYSERR 3000; opensas: ERROR
     200-322 and &SYSERR 1012. The 3000 is not about masking: SAS gives a
     DATA step 3000 whenever the error is 180-322 (`data _null_; foobar x;
     run;` too), where opensas gives every failed DATA step 1012.
   expect-rc: 1 */
%let b=%qscan(%str('a b'),1);
%put B=[&b] L=%length(&b);
%let a=%scan(%str('a b'),1);
%put A=[&a] L=%length(&a);
%let c=%scan(%str("x y"),1);
%put C=[&c] L=%length(&c);
%let v=%str(%'abc%');
data _null_;
  if &v='abc' then put 'eq';
run;
%put SYSERR=&syserr;

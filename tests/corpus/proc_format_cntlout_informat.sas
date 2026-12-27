/* GAP-missingrest: CNTLOUT= of a catalog that holds informats. Real SAS 9.4
   M9 (SAS Studio) writes exactly these rows (the PUT lines below, D-037 log):
   - numeric and picture formats by name, character formats, then numeric
     informats (TYPE I) and character informats (TYPE J);
   - a missing key is `.`, `.A`, `._` right-aligned like a number, missing
     keys first;
   - an informat's LABEL is the number in BESTw. right-aligned in the LABEL
     length w (the longest text label of the data set: 7 here, so 1.23E11),
     a missing `.`/`.A`, _SAME_, _ERROR_ or the text;
   - HLO: U(pcase) J(ust) I (a numeric key) L H O; rows are the numeric keys,
     OTHER, then the quoted keys, or the quoted keys then OTHER;
   - SELECT/EXCLUDE take @name and @$name for informats. */
options ls=200;
proc format;
  value zf 1='one' .A-.C='miss' ._='us' other='o';
  value $zc 'a'='A';
  picture zp low-high='009.9';
  invalue ai 'a'=1 'b'=-2.5 'na'=.A 'u'=._ 'd'=. other=_same_;
  invalue bi (upcase just) 'YES'=1 0-<10=5 10-high=_same_ low-<0=_error_ .=0 .A-.Z=99 other=1e10;
  invalue $bj (upcase) 'X'<-<'Z'=' lead' other=_error_;
  invalue di 'q'=123456789012 'r'=0.1234567890123 's'=1e-5 't'=1e15;
run;
proc format cntlout=c; run;
data _null_; set c;
  l=vlength(label); s=vlength(start);
  put fmtname $8. '|' start $char20. '|' end $char20. '|' label $char9. '|' l= s= min max default length fuzz '|' prefix $2. '|' mult '|' fill $1. '|' noedit '|' type $1. sexcl $1. eexcl $1. '|' hlo $6. '|' decsep $1. dig3sep $1. '|' datatype $8. '|' language $8. '|';
run;
proc format cntlout=c2; select @ai $zc; run;
data _null_; set c2; put fmtname= type=; run;
proc format cntlout=c3; select @$bj zf; run;
data _null_; set c3; put fmtname= type=; run;
proc format cntlout=c4; exclude @ai @bi @di zp; run;
data _null_; set c4; put fmtname= type=; run;

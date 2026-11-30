/* GH#68: &SYSINFO with an ID statement. SAS 9.4 merges the two data sets in ID
   order: unmatched keys set 64 / 128, a duplicate key present on one side only
   is an observation of that side only, the same duplicate on both sides pairs
   up, and the ID variables' own attributes count (label 32 + format 8 = 40).
   A character key matches across different lengths (16 is the length bit).
   Values are those SAS 9.4 reports for this program. */
%macro rec(k);
  %global s_&k;
  %let s_&k=&sysinfo;
%mend;
data a; do id=1 to 4; x=id*10; output; end; run;
data b; set a; if id ne 2; run;
data c; set a; if id ne 3; if id=4 then x=99; run;
proc compare base=a compare=b noprint; id id; run; %rec(base_extra)
proc compare base=b compare=a noprint; id id; run; %rec(comp_extra)
proc compare base=b compare=c noprint; id id; run; %rec(both_extra_value)
/* the same two data sets matched by position: only the shifted values differ */
proc compare base=b compare=c noprint; run; %rec(positional)
data d; set a; output; if id=2 then output; run;
proc compare base=a compare=d noprint; id id; run; %rec(dup_in_comp)
proc compare base=d compare=a noprint; id id; run; %rec(dup_in_base)
proc compare base=d compare=d noprint; id id; run; %rec(dup_both)
data il; set a; label id='Key'; format id 5.; run;
proc compare base=a compare=il noprint; id id; run; %rec(id_attributes)
proc compare base=a compare=il noprint; id id; var x; run; %rec(id_attributes_var)
data k1; a=1; b=1; x=5; output; a=1; b=2; x=6; output; a=2; b=1; x=7; output; run;
data k2; a=1; b=1; x=5; output; a=1; b=3; x=6; output; a=2; b=1; x=8; output; run;
proc compare base=k1 compare=k2 noprint; id a b; run; %rec(two_keys)
data kc1; length s $3; s='a'; x=1; output; s='b'; x=2; output; run;
data kc2; length s $5; s='a'; x=1; output; s='b'; x=3; output; s='c'; x=1; output; run;
proc compare base=kc1 compare=kc2 noprint; id s; run; %rec(char_key_length)
data w1; id=1; x=1; output; id=2; x=2; output; run;
data w2; id=1; x=1; z=1; label x='L'; output; id=3; x=2; output; run;
proc compare base=w1 compare=w2 noprint; id id; run; %rec(id_mixed)
proc compare base=w1 compare=w2 noprint; id id; var x; run; %rec(id_mixed_var)
data e1; id=1; x=1; stop; run;
proc compare base=e1 compare=w1 noprint; id id; run; %rec(id_empty_base)
proc compare base=e1 compare=e1 noprint; id id; run; %rec(id_empty_both)
data idm; set a; if id=2 then id=.; run;
proc sort data=idm; by id; run;
proc compare base=idm compare=idm noprint; id id; run; %rec(id_missing_key)
data _null_;
  put "base_extra &s_base_extra";
  put "comp_extra &s_comp_extra";
  put "both_extra_value &s_both_extra_value";
  put "positional &s_positional";
  put "dup_in_comp &s_dup_in_comp";
  put "dup_in_base &s_dup_in_base";
  put "dup_both &s_dup_both";
  put "id_attributes &s_id_attributes";
  put "id_attributes_var &s_id_attributes_var";
  put "two_keys &s_two_keys";
  put "char_key_length &s_char_key_length";
  put "id_mixed &s_id_mixed";
  put "id_mixed_var &s_id_mixed_var";
  put "id_empty_base &s_id_empty_base";
  put "id_empty_both &s_id_empty_both";
  put "id_missing_key &s_id_missing_key";
run;

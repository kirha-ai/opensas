/* STAT-ARRAYLIST-001: `_numeric_`, `_character_` and `_all_` cover only the
   variables defined BEFORE the statement that names them (ARRAY, function and
   CALL MISSING `of` lists, FORMAT, ATTRIB, RETAIN, PUT (list)(=)), while KEEP,
   DROP and a bare `put _all_` see the whole step. Assignments, SET, MERGE,
   INPUT, LENGTH-first, RETAIN, FORMAT, LABEL and ARRAY members before and
   after the list. Expected lines are the real SAS 9.4 PUT output of these
   exact steps (three batched sasrun runs, 2026-11-29, invented data). */
data one; x1=1; x2=2; s1='p'; output; run;
data two; y1=5; s2='q'; output; run;
data _null_; a=1; b=2; array nn{*} _numeric_; c=3; n=dim(nn); put 'A1 ' n= ; do i=1 to dim(nn); v=vname(nn{i}); put 'A1E ' i= v=; end; run;
data _null_; length s $3; a=1; array cc{*} _character_; t='z'; n=dim(cc); put 'A2 ' n= ; run;
data _null_; a=1; tot=sum(of _numeric_); b=10; put 'A3 ' tot=; run;
data _null_; a=1; b=2; tot=n(of _numeric_); c=10; put 'A4 ' tot=; run;
data _null_; a=1; b=2; tot=sum(of _numeric_) + 0; put 'A5 ' tot=; run;
data _null_; set one; array nn{*} _numeric_; c=3; n=dim(nn); put 'A6 ' n=; run;
data _null_; array nn{*} _numeric_; set one; c=3; n=dim(nn); put 'A7 ' n=; run;
data _null_; set one end=eof; array nn{*} _numeric_; n=dim(nn); put 'A8 ' n=; run;
data _null_; input p q; array nn{*} _numeric_; r=1; n=dim(nn); put 'A9 ' n=; datalines;
1 2
;
data _null_; if 0 then c=3; a=1; array nn{*} _numeric_; z=1; n=dim(nn); put 'A10 ' n=; run;
data _null_; length z 8; retain w 0; a=1; array nn{*} _numeric_; n=dim(nn); put 'A11 ' n=; do i=1 to dim(nn); v=vname(nn{i}); put 'A11E ' v=; end; run;
data k1; a=1; s='x'; keep _numeric_; b=2; t='y'; run;
data _null_; set k1; put 'A15 ' _all_; run;
data k2; a=1; s='x'; drop _character_; b=2; t='y'; run;
data _null_; set k2; put 'A16 ' _all_; run;
data k3; a=1; s='x'; retain _all_; b=2; t='y'; run;
data _null_; set k3; put 'A17 ' _all_; run;
data k4; a=1.5; format _numeric_ 8.3; b=2.5; run;
data _null_; set k4; put 'A18 ' a= b=; run;
data _null_; merge one two; array nn{*} _numeric_; z=1; n=dim(nn); put 'A19 ' n=; run;
data _null_; format f 8.; a=1; array nn{*} _numeric_; n=dim(nn); put 'A20 ' n=; run;
data _null_; array e{2} e1 e2; array nn{*} _numeric_; n=dim(nn); put 'A21 ' n=; run;
data _null_; a=1; call missing(of _all_); b=2; put 'A22 ' a= b=; run;
data _null_; s='a'; x=cats(of _character_); t='b'; put 'A23 ' x=; run;
data _null_; a=1; array nn{*} _numeric_; n=dim(nn); put 'A24 ' n=; run;
data _null_; s='a'; array nn{*} _numeric_; n=dim(nn); put 'A25 ' n=; run;
data _null_; b=1; a=2; array nn{*} _all_; c=3; do i=1 to dim(nn); v=vname(nn{i}); put 'A26 ' v=; end; run;
data _null_; a=1; tot=sum(of _all_); b=4; put 'A27 ' tot=; run;
data k6; a=1; attrib _numeric_ format=5.1; b=2; run;
data _null_; set k6; put 'A29 ' a= b=; run;
data _null_; a=1; t=nmiss(of _numeric_); put 'B1 ' t=; run;
data _null_; a=1; t=sum(of _numeric_); retain b 10; put 'B2 ' t=; run;
data _null_; a=1; if sum(of _numeric_) > 0 then z=1; put 'B3 ' z=; t=nmiss(of _numeric_); put 'B3b ' t=; run;
data _null_; a=1; call missing(of _all_); retain b 10; put 'B4 ' a= b=; run;
data _null_; a=1; t=sum(of _numeric_); input q; put 'B5 ' t=; datalines;
7
;
data _null_; retain b 10; a=1; t=sum(of _numeric_); put 'B6 ' t=; run;
data _null_; set one; by x1; array nn{*} _numeric_; n=dim(nn); put 'B7 ' n=; run;
data _null_; set one(in=ina); array nn{*} _numeric_; n=dim(nn); put 'B8 ' n=; run;
data _null_; input k; if k=1 then a=5; retain _numeric_; if k=1 then c=7; put 'B11 ' a= c=; datalines;
1
2
;
data _null_; a=1; do i=1 to 1; t=sum(of _numeric_); end; retain b 10; put 'B12 ' t=; run;
data _null_; a=1; array nn{*} _numeric_; do i=1 to dim(nn); v=vname(nn{i}); put 'B13 ' v=; end; run;
data _null_; a=1; t=max(of _numeric_, 5); retain b 10; put 'B15 ' t=; run;
data _null_; a=1; array nn{*} _numeric_; retain b 10; t=sum(of nn{*}); put 'B17 ' t=; run;
data _null_; infile datalines end=eof; input p; array nn{*} _numeric_; n=dim(nn); put 'B22 ' n=; datalines;
1
;
data _null_; a=1; label a='LA'; array nn{*} _numeric_; n=dim(nn); put 'B24 ' n=; run;
data _null_; label q='LQ'; a=1; array nn{*} _numeric_; n=dim(nn); put 'B25 ' n=; run;
data _null_; a=1; s='x'; put 'C1 ' (_all_) (=); b=2; t='y'; run;
data _null_; a=1; s='x'; put 'C2 ' (_character_) (=); b=2; t='y'; run;
data _null_; a=1; if nmiss(of _numeric_) = 1 then z=1; put 'C4 ' z=; run;
data _null_; a=1; do i=1 to n(of _numeric_); end; put 'C5 ' i=; run;
data _null_; set one; a=1; put 'C7 ' (_numeric_) (=); b=2; run;
data _null_; a=1; where_ok=1; array nn{*} _numeric_; if 0 then do; array mm{*} _numeric_; end; q=dim(mm); put 'C8 ' q=; run;
data _null_; x=1; select; when (sum(of _numeric_) > 0) y=1; otherwise y=0; end; put 'C9 ' y=; run;
data _null_;
  length name $ 5 city $ 8;
  name = "Bob";
  city = "Rome";
  age = 42;
  put _all_;
  put (_character_) (=);
  put (_numeric_) (=);
  later = 7;
run;
data _null_; s='a'; length t $10; t=catx('-', of _character_); retain u 'zz'; put 'B16 ' t=; run;
data _null_; set two; set one; array nn{*} _numeric_; n=dim(nn); put 'B18 ' n=; run;
data _null_; a=1; length q 8; array nn{*} _numeric_; n=dim(nn); put 'B20 ' n=; run;
data _null_; a=1; array nn{*} _numeric_; length q 8; n=dim(nn); put 'B21 ' n=; run;

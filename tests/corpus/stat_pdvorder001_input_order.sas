/* STAT-PDVORDER-001: DATA step variable order (first definition) when INPUT is
 * mixed with assignments, sum statements, FORMAT, INFORMAT, LABEL, ATTRIB,
 * LENGTH, ARRAY, RETAIN, SET and MERGE before, between and after it, INPUT
 * nested in IF/DO, several INPUT statements, and steps without INPUT. LABEL,
 * ATTRIB LABEL= and RETAIN without an initial value position a variable but do
 * not define it: it is output only when a later statement defines or reads it.
 * Every expected line comes from real SAS 9.4 runs (2026-11-29) of programs
 * containing exactly these independent steps (plus the disclosed-gap steps
 * omitted here). Invented data. Disclosed gaps (opensas still differs):
 * LENGTH after another declaring statement (SAS: `x=1; length q 8; input p q;`
 * -> x q p; `set a; length l 8;` -> i l), OF x--y range lists, KEEP x--y. */
options nocenter nodate nonumber;
data a; do i=1 to 3; output; end; run;
data m; do id=1 to 2; v=id*10; output; end; run;
data t; do id=1 to 2; w=id; output; end; run;
data p01; x=1; input a; y=2; input b;
datalines;
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
;
data p02; input a; x=1;
datalines;
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
;
data p03; c+1; input a b;
datalines;
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
;
data p04; input a; c+1; input b;
datalines;
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
;
data p05; format q 8.; input p q;
datalines;
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
;
data p06; input p; format q 8. r 8.; input q;
datalines;
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
;
data p07; informat q 8.; input p q;
datalines;
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
;
data p08; label q='l'; input p q;
datalines;
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
;
data p09; input p; label q='l' r='m'; input r q;
datalines;
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
;
data p10; attrib q length=8; input p q;
datalines;
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
;
data p11; attrib q label='l'; input p q;
datalines;
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
;
data p12; attrib q format=8.; input p q;
datalines;
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
;
data p13; length q 8; input p q;
datalines;
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
;
data p16; input p q; length q 8 z 8;
datalines;
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
;
data p17; array r{2} r1 r2; input k r1 r2;
datalines;
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
;
data p18; input k; array r{2} r2 r1; input r1;
datalines;
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
;
data p19; retain q; input p q;
datalines;
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
;
data p20; input p; retain q 0; input r q;
datalines;
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
;
data p21; x=1; input z; set a;
datalines;
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
;
data p22; input z; x=1; set a; y=1;
datalines;
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
;
data p23; set a; x=1; input z; y=1;
datalines;
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
;
data p24; input z; merge m t; by id;
datalines;
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
;
data p25; x=1; merge m t; by id; input z; y=1;
datalines;
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
;
data p26; if _n_=1 then input a; x=1; input b;
datalines;
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
;
data p27; x=1; if _n_>0 then do; input a b; y=1; end; z=1;
datalines;
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
;
data p28; do j=1 to 1; input a; end; x=1;
datalines;
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
;
data p29; input a @; x=1; input b @; y=2; input c;
datalines;
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
;
data p30; input a b; x=1; input b c a;
datalines;
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
;
data p31; x=1; input x y;
datalines;
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
;
data p32; label y='l'; format x 8.; input x y; length z 8;
datalines;
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
;
data p35; label q='l'; x=1; input p q;
datalines;
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
;
data p36; label q='l'; length q $3; input p q $;
datalines;
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
;
data p37; input p @; label q='l'; x=1; input q;
datalines;
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
;
data p38; array w{*} w1-w2; x=1; input w2 k;
datalines;
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
;
data p39; informat q $5.; x=1; input p q;
datalines;
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
;
data p40; attrib q length=$4 r label='m'; input r p q;
datalines;
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
1 2 3 4 5 6 7 8
;
data n01; x=1; set a; y=2; output; stop; run;
data n02; label q='l'; x=1; set a; output; stop; run;
data n03; label zz='l'; x=1; output; stop; run;
data n04; set a; label q='l'; x=1; output; stop; run;
data n05; attrib q label='l'; set a; output; stop; run;
data n07; if 0 then set a; x=1; output; stop; run;
data n08; x=1; label q='l'; q=2; output; stop; run;
data n09; label q='l'; length q $3; x=1; output; stop; run;
data n10; label q='l'; merge m t; by id; x=1; output; stop; run;
data _null_;
  file print;
  length ds $8 names $300;
  do ds = 'p01', 'p02', 'p03', 'p04', 'p05', 'p06', 'p07', 'p08', 'p09', 'p10', 'p11', 'p12', 'p13', 'p16', 'p17', 'p18', 'p19', 'p20', 'p21', 'p22', 'p23', 'p24', 'p25', 'p26', 'p27', 'p28', 'p29', 'p30', 'p31', 'p32', 'p35', 'p36', 'p37', 'p38', 'p39', 'p40', 'n01', 'n02', 'n03', 'n04', 'n05', 'n07', 'n08', 'n09', 'n10';
    d = open(ds); names = '';
    do i = 1 to attrn(d, 'NVARS'); names = catx(' ', names, varname(d, i)); end;
    rc = close(d); names = catx(': ', ds, names); put names;
  end;
  stop;
run;
data r01; label i='l'; x=1; set a; output; stop; run;
data r02; label q='l'; x=1; y=q; output; stop; run;
data r03; label q='l'; x=1; if 0 then q=1; output; stop; run;
data r04; label q='l'; x=1; put q=; output; stop; run;
data r05; retain q; x=1; y=q; output; stop; run;
data r06; retain q; x=1; q='abc'; output; stop; run;
data r07; label q='l'; x=1; q='abc'; c=vtype(q); output; stop; run;
data r08; attrib q label='l'; retain r; x=1; r=2; q=3; output; stop; run;
data r09; label q='l'; x=1; array z{*} q; output; stop; run;
data r10; label q='l'; x=1; keep x q; output; stop; run;
data r11; retain q; x=1; keep x q; output; stop; run;
data r12; label q='l'; x=1; format q 8.; output; stop; run;
data r13; label q='l'; x=1; length q 8; output; stop; run;
data r14; label q='l'; x=1; q+1; output; stop; run;
data r15; retain q; label r='l'; x=1; input r q;
datalines;
1 2
;
data r16; label q='l'; x=1; do q=1 to 1; end; output; stop; run;
data r17; label q='l'; merge m t; by id; x=1; q=1; output; stop; run;
data r18; retain p 5; label q='l'; x=1; input q;
datalines;
1 2
;
data _null_;
  file print;
  length ds $8 names $300;
  do ds = 'r01', 'r02', 'r03', 'r04', 'r05', 'r06', 'r07', 'r08', 'r09', 'r10', 'r11', 'r12', 'r13', 'r14', 'r15', 'r16', 'r17', 'r18';
    d = open(ds); names = '';
    do i = 1 to attrn(d, 'NVARS'); names = catx(' ', names, varname(d, i)||'/'||vartype(d,i)); end;
    rc = close(d); names = catx(': ', ds, names); put names;
  end;
  stop;
run;
/* A read (CALL MISSING, SELECT, IF, DO WHILE, function argument, array member)
   defines a RETAIN/LABEL-positioned variable (real SAS 9.4 run). */
data e1; retain q; x=1; call missing(q); output; stop; run;
data e2; retain q; x=1; select (q); when (.) y=1; otherwise y=2; end; output; stop; run;
data e3; retain q; x=1; if q=. then y=1; output; stop; run;
data e4; retain q; x=1; do while (q>0); end; output; stop; run;
data e5; retain q; x=1; z=ifn(q=.,1,0); output; stop; run;
data e6; label q='l'; x=1; array aa{1} q; aa{1}=2; output; stop; run;
data _null_; file print;
  length ds $8 names $300;
  do ds = 'e1','e2','e3','e4','e5','e6';
    d = open(ds); names = '';
    do i = 1 to attrn(d, 'NVARS'); names = catx(' ', names, varname(d, i)); end;
    rc = close(d); names = catx(': ', ds, names); put names;
  end;
  stop;
run;

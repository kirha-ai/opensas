/* STAT-PDVORDER-001: LENGTH and ATTRIB LENGTH= take their variable's position
 * at their own statement (first definition) when another declaring statement
 * comes first — assignment, IF-THEN assignment, RETAIN with a value, FORMAT,
 * INPUT, SET, MERGE — and inside a DO block; LENGTH's own semantics stay:
 * first-definition length (a later char LENGTH is ignored with a WARNING),
 * char vs numeric, SET-sourced lengths (LENGTH after SET keeps the source
 * length, LENGTH before SET wins).
 * Every expected line comes from real SAS 9.4 runs (2026-11-29) of programs
 * containing exactly these steps (invented data). Not covered here (disclosed):
 * `x=1; length q $3; y=q;` gives y length 3 in SAS, opensas 0; RETAIN without
 * an initial value still outputs the variable. */
options nocenter nodate nonumber;
data a; do i=1 to 3; output; end; run;
data b; length c $5; i=1; c='abcde'; output; run;
data L01; x=1; length q 8; y=2; q=3; output; stop; run;
data L03; set a; length l 8; x=1; output; stop; run;
data L05; retain r 1; length q 8; x=1; q=2; output; stop; run;
data L06; x=1; attrib q length=8; y=2; q=3; output; stop; run;
data L07; x=1; length q $3; y=2; q='a'; output; stop; run;
data L08; if 0 then x=1; length q 8; y=1; q=1; output; stop; run;
data L02; x=1; attrib q length=8; input p q;
datalines;
1 2 3
1 2 3
;
data L04; x=1; length q $3; input p q $;
datalines;
1 2 3
1 2 3
;
data L09; input p; length q 8 r 8; input r q;
datalines;
1 2 3
1 2 3
;
data s1; set b; length c $10; x=1; lc=vlength(c); put 's1 ' lc= c=; run;
data s3; set b; length i 4 z 4; z=1; run;
data s4; x='abc'; length x $10; y=1; lx=vlength(x); put 's4 ' lx=; run;
data s5; length q $3; q='abcdef'; put 's5 ' q=; run;
data s6; x=1; length q $3; q='abcdef'; lq=vlength(q); put 's6 ' q= lq=; run;
data s7; x=1; if 1 then do; length q 8; end; y=1; q=2; run;
data s8; x=1; length q $3; y=q; run;
data s10; length c $10; set b; lc=vlength(c); put 's10 ' lc=; run;
data s12; x=1; length q $3; q='ab'; length q $8; lq=vlength(q); put 's12 ' lq=; run;
data s13; merge b; length m 8; n=1; run;
data s14; x=1; length q r $4 s 8; s=1; r='z'; run;
data s15; x=1; length q 8; set b; run;
data s16; x=1; attrib a length=8 b format=8.; y=1; a=1; b=1; run;
data s17; x=1; do; length q $2; end; y=1; q='a'; run;
data s18; set b; length c $10 n 4; n=1; run;
data _null_;
  file print;
  length ds $8 names $300;
  do ds = 'L01', 'L03', 'L05', 'L06', 'L07', 'L08', 'L02', 'L04', 'L09',
          's1', 's3', 's4', 's5', 's6', 's7', 's8', 's10', 's12', 's13', 's14',
          's15', 's16', 's17', 's18';
    d = open(ds); names = '';
    if d > 0 then do i = 1 to attrn(d, 'NVARS'); names = catx(' ', names, varname(d, i)); end;
    rc = close(d);
    put ds +(-1) ': ' names;
  end;
run;

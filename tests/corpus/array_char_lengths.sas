/* GAP-charlenunknown: lengths and positions of the members of a character
   array. SAS 9.4 (every V and D line below is what SAS 9.4 M9 writes for this
   program): a member that already exists keeps its length; a member the ARRAY
   statement creates gets the `$w` of the statement, or without `w` the longest
   length among the members that already exist, or 8 when none does. Initial
   values and assignments are truncated to that length. Members are positioned
   at the ARRAY statement, after the variables defined before it. */
%macro show(ds);
proc contents data=&ds out=_c noprint; run;
proc sort data=_c; by varnum; run;
data _null_; set _c; length line $200;
  line=catx(' ', "V &ds", varnum, name, type, length);
  put line;
run;
data _null_; set &ds; array _ch{*} _character_; length line $200;
 line="D &ds";
 do _i=1 to dim(_ch); line=catx('|',line,cats('[',_ch{_i},']')); end; put line; run;
%mend;
data a; length g $2 h $10; x=1; g='ab'; h='hh'; run;
data b1; set a; array f{2} $ ('abcdefghijk','b'); run;
%show(b1)
data b2; set a; array f{2} $4 g h; g='wxyz'; h='abcdefghijklmn'; run;
%show(b2)
data b3; length e1 $12; array e{2} $ e1 e2; e1='abcdefghijklmn'; e2='abcdefghijklmn'; run;
%show(b3)
data b4; c1='abcdefghijkl'; array c{2} $ c1 c2; c2='abcdefghijkl'; run;
%show(b4)
data b5; array c{2} $ c1 c2; length c2 $20; c1='abcdefghijkl'; c2='abcdefghijkl'; run;
%show(b5)
data b6; array t{3} $5 _temporary_ ('abcdefg','b','c'); y=t{1}; array u{2} $ _temporary_; u{1}='abcdefghijkl'; z=u{1}; run;
%show(b6)
data b7; set a; array c{2} $4 c1 c2; c1='abcdefg'; array n{2} n1 n2; n1=3; array e{2} $ e1 e2; e1='abcdefghij'; array f{2} $3 ('a','b'); run;
%show(b7)
data b8; array c{2} $ c1 c2 ('a','b'); array d{*} $ d1-d3 ('abcdefghijkl' 'x' 'y'); array q{2} $; q1='abcdefghijk'; run;
%show(b8)
data b9; array c{3} $12; c1='abcdefghijklmnop'; w=c2||'x'; run;
%show(b9)
data c1; length a1 $3 a2 $12; array a{3} $ a1 a2 a3; a3='abcdefghijklmnopq'; run;
%show(c1)
data c2; length a2 $12; array a{3} $ a1 a2 a3; a1='abcdefghijklmnopq'; a3=a1; run;
%show(c2)
data c3; length a1 $12; array a{3} $5 a1 a2 a3; a2='abcdefghijklmnopq'; run;
%show(c3)
data c4; set a; array z{3} $ g h k; k='abcdefghijklmnopq'; run;
%show(c4)
data c5; set a; array z{3} $ k g h; k='abcdefghijklmnopq'; run;
%show(c5)
data c7; length a3 $3 a2 $12; array a{3} $ a1 a2 a3; a1='abcdefghijklmnopq'; run;
%show(c7)
data c8; length a1 $3; array a{2} $ a1 a2 ('abcdef','abcdef'); run;
%show(c8)
data c10; array z{2} $ g k; set a; k='abcdefghijklmnopq'; run;
%show(c10)
data c11; length q1 $3; array q{2} $; q2='abcdefghijklmnopq'; run;
%show(c11)
data c12; array t{2} $ _temporary_ ('abcdefghijkl','b'); y=t{1}; run;
%show(c12)
data c13; length a1 $12 a2 $3; array a{3} $ a1 a2 a3; a3='abcdefghijklmnopq'; run;
%show(c13)
data c14; length a1 $3; array a{3} $ a1 a2 a3; a2='abcdefghijklmnopq'; run;
%show(c14)
data c15; length a1 $30; array a{3} $ a1 a2 a3; a2='abcdefghijklmnopq'; b=a2; run;
%show(c15)
data c16; set a; array z{2} $ zz h; zz='abcdefghijklmnopq'; run;
%show(c16)
data c17; set a; array z{2} $ zz x2; zz='abcdefghijklmnopq'; array n{2} g2 x; g2=5; run;
%show(c17)

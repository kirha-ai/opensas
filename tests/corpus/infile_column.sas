/* FEAT-infilecolumn (GH#143): INFILE COLUMN=variable (alias COL=) holds the
   column of the input pointer after each INPUT. It is 1 before the first
   INPUT, is carried into the next iteration, and is not written to the data
   set. Every value in the expected output is what real SAS 9.4 M9 printed
   for this same file (the lines of both listings were compared one to one).

   The pointer rules the steps below pin:
   - list input: one past the delimiter that ended the value, at most the
     record end + 1; a value the record end ended under DSD: record end + 2;
   - column and formatted input: one past the field, at most record end + 1;
   - @n and +n move it past the record end; a read from out there leaves it
     (list input) or brings it back to record end + 1 (formatted input);
   - an instream record is an 80-column card: its end is column 80. */
filename u temp;
data _null_; file u; put 'ab,cde,f'; put 'x,,z'; run;
filename b temp;
data _null_; file b; put 'ab   cde f'; put ' x  yy'; put 'q'; run;
filename p temp;
data _null_; file p; put 'ab|cde|f'; put 'x||z'; put 'a| b |c'; run;
filename f temp;
data _null_; file f; put 'abcdefghij'; put 'xyz'; put '12345678901234'; run;
filename n temp;
data _null_; file n; put '1 2 3'; put '4 5'; put '6'; run;
filename q temp;
data _null_; file q; put 'h1,h2,h3'; put '"a,b",cc,'; put 'x,"y ""z""",w'; put ',,'; put 'solo'; put 'k,"m"'; run;

/* the GH#143 program: DSD list input, one field per INPUT */
data _null_;
  file print;
  put 'A0 ' _n_= c= len=;
  infile u dsd column=c length=len truncover;
  input a $ @;  put 'A1 ' c= len=;
  input b $ @;  put 'A2 ' c=;
  input d $ @;  put 'A3 ' c=;
  input e $ @;  put 'A4 ' c=;
  input;        put 'A5 ' c=;
run;
/* not written to the data set, usable in an assignment */
data chk; infile u dsd col=c; input a $ b $ d $; cc = c; run;
data _null_; file print; set chk; put 'A6 ' _all_; run;

/* the shape that measures every cell of a delimited file in one pass */
data _null_;
  file print;
  infile q dsd delimiter=',' truncover lrecl=32767 firstobs=2 end=__eof column=__col length=__linelen;
  input @;
  __prev = 1;
  do __i = 1 to 4;
    input __skip $ @;
    __w = __col - __prev - 1;
    put 'B1 ' _n_= __i= __col= __linelen= __w= __eof=;
    __prev = __col;
  end;
  input;
run;

/* blank-delimited list input */
data _null_;
  file print;
  put 'C0 ' _n_= c=;
  infile b column=c truncover;
  input a $ @;  put 'C1 ' c=;
  input b $ @;  put 'C2 ' c=;
  input d $ @;  put 'C3 ' c=;
  input e $ @;  put 'C4 ' c=;
  input;        put 'C5 ' c=;
run;
data _null_; file print; infile b col=c missover; input a $ b $ d $; put 'C6 ' _n_= c=; run;
data _null_; file print; infile b col=c; input a $ b $; put 'C7 ' _n_= c= a= b=; run;
data _null_;
  file print;
  infile b column=c truncover;
  array v{2} $ v1 v2;
  do i = 1 to 2; input v{i} @; put 'C8 ' c=; end;
  input a :$10. @; put 'C9 ' c=;
run;

/* DLM= without DSD, then with it */
data _null_;
  file print;
  infile p dlm='|' column=c truncover;
  input a $ @;  put 'D1 ' c=;
  input b $ @;  put 'D2 ' c=;
  input d $ @;  put 'D3 ' c=;
  input e $ @;  put 'D4 ' c=;
  input;        put 'D5 ' c=;
run;
data _null_;
  file print;
  infile p dlm='|' dsd column=c truncover;
  input a $ @;  put 'D6 ' c=;
  input b $ @;  put 'D7 ' c=;
  input d $ @;  put 'D8 ' c=;
  input e $ @;  put 'D9 ' c=;
run;
data _null_; file print; infile p dlm='|' column=c; input a $ b $ d $ e $ @; put 'D10 ' c= _n_= e=; run;
data _null_; file print; infile u dsd column=c; input a $ b $ d $ e $ @; put 'D11 ' c= _n_= e=; run;
/* DSD with quoted fields */
data _null_;
  file print;
  infile q dsd column=c truncover;
  input a $ @;  put 'D12 ' c=;
  input b $ @;  put 'D13 ' c=;
  input d $ @;  put 'D14 ' c=;
  input e $ @;  put 'D15 ' c=;
run;
/* DSD with pointer controls, formatted and column input */
data _null_;
  file print;
  infile u dsd column=c truncover;
  input a $ b $ d $ @;   put 'D16 ' c=;
  input e $3. @;         put 'D17 ' c=;
  input +1 @;            put 'D18 ' c=;
  input @2 g $ @;        put 'D19 ' c= g=;
  input @4 h $2. @;      put 'D20 ' c= h=;
  input i $ @;           put 'D21 ' c= i=;
  input @30 j $ @;       put 'D22 ' c= j=;
  input @3 @; input j $ 5-6 @;  put 'D23 ' c= j=;
  input j $ 15-16 @;     put 'D24 ' c= j=;
  input j $ @;           put 'D25 ' c= j=;
run;

/* column input under each overflow mode */
data _null_;
  file print;
  infile f column=c truncover;
  input a $ 1-3 @;   put 'E1 ' c=;
  input b $ 5-6 @;   put 'E2 ' c=;
  input d $ 9-12 @;  put 'E3 ' c= d=;
  input e $ 2 @;     put 'E4 ' c= e=;
  input e $ 20-22 @; put 'E5 ' c=;
  input g $ @;       put 'E6 ' c= g=;
run;
data _null_;
  file print;
  infile f column=c missover;
  input a $ 1-3 @;   put 'E7 ' c=;
  input d $ 9-12 @;  put 'E8 ' c= d=;
run;
data _null_;
  file print;
  infile f column=c;
  input a $ 1-3 @;   put 'E9 ' _n_= c= a=;
  input d $ 9-12 @;  put 'E10 ' c= d=;
run;

/* formatted input and the pointer controls */
data _null_;
  file print;
  infile f column=c truncover;
  input a $3. @;      put 'F1 ' c=;
  input @5 b $2. @;   put 'F2 ' c=;
  input +2 d $1. @;   put 'F3 ' c= d=;
  input e $5. @;      put 'F4 ' c= e=;
  input @20 @;        put 'F5 ' c=;
  input +1 @;         put 'F6 ' c=;
  input x $ @;        put 'F7 ' c= x=;
  input @20 y $2. @;  put 'F8 ' c=;
  input @3 @;         put 'F9 ' c=;
  input +1 @;         put 'F10 ' c=;
  input g $2. @;      put 'F11 ' c=;
  k = 4;
  input @k @;         put 'F12 ' c=;
  input @(k*2) @;     put 'F13 ' c=;
  input @(k*20) @;    put 'F14 ' c=;
  input @1 @; input @'c' @;   put 'F15 ' c=;
  input @'y' @;       put 'F16 ' c=;
  input @'zz' @;      put 'F17 ' c=;
  input +3 @;         put 'F18 ' c=;
run;
data _null_;
  file print;
  infile f column=c missover;
  input a $5. @;  put 'F19 ' c= a=;
  input b $5. @;  put 'F20 ' c= b=;
  input d 3. @;   put 'F21 ' c= d=;
run;
data _null_;
  file print;
  infile f column=c;
  input a $5. @;  put 'F22 ' _n_= c= a=;
  input b $5. @;  put 'F23 ' c= b=;
  input d ?? 4. @;   put 'F24 ' c= d=;
run;
data _null_;
  file print;
  infile f column=c truncover;
  n = 4;
  input v $varying8. n @; put 'F25 ' c= v=;
  n = 20;
  input v $varying8. n @; put 'F26 ' c= v=;
  input v $varying8. n @; put 'F27 ' c= v=;
run;
/* list and formatted reads mixed */
data _null_;
  file print;
  infile n column=c truncover;
  input x 1. @;  put 'F28 ' c=;
  input y @;     put 'F29 ' c= y=;
  input z 2. @;  put 'F30 ' c= z=;
  input w @;     put 'F31 ' c= w=;
run;

/* a line held across iterations (@@) and within one (@) */
data _null_;
  file print;
  put 'G0 ' _n_= c=;
  infile n column=c;
  input x @@; put 'G1 ' x= c=;
run;
data _null_;
  file print;
  put 'G2 ' _n_= c=;
  infile n column=c;
  input x @; put 'G3 ' x= c=;
  input y @; put 'G4 ' y= c=;
run;

/* INPUT with no variables */
data _null_;
  file print;
  infile f column=c length=l;
  put 'H0 ' c= l=;
  input;          put 'H1 ' c= l=;
  input @;        put 'H2 ' c= l=;
  input @;        put 'H3 ' c= l=;
  input a $2. @;  put 'H4 ' c= l=;
  input;          put 'H5 ' c= l=;
  stop;
run;

/* a record shorter than the INPUT asks for */
data _null_; file print; infile n column=c; input x y z; put 'I1 ' _n_= c= x= y= z=; run;
data _null_;
  file print;
  infile n column=c truncover;
  input x y z @; put 'I2 ' _n_= c= x= y= z=;
  input w @;     put 'I3 ' c=;
run;
data _null_; file print; infile n column=c missover; input x y z @; put 'I4 ' _n_= c= x= y= z=; run;

/* record advances */
data _null_;
  file print;
  infile n column=c truncover;
  input x / y @; put 'J1 ' c= x= y=;
  stop;
run;
data _null_; file print; infile n column=c; input x #2 y; put 'J2 ' c= x= y=; run;
data _null_;
  file print;
  infile b column=c truncover;
  input a $ / @; put 'J3 ' c= a=;
  input b $ @;   put 'J4 ' c= b=;
  stop;
run;

/* LRECL= and PAD change where the record ends */
data _null_;
  file print;
  infile f column=c truncover lrecl=5 length=l;
  input a $ @;   put 'K1 ' c= l=;
  input b $3. @; put 'K2 ' c=;
run;
data _null_;
  file print;
  infile f column=c pad lrecl=20;
  input a $ @;         put 'K3 ' c=;
  input b $ @;         put 'K4 ' c=;
  input @15 d $10. @;  put 'K5 ' c= _n_=;
run;

/* two files, each with its own variable */
data _null_;
  file print;
  infile u dsd column=c1 truncover;
  input a $ @;      put 'L1 ' c1= c2=;
  infile b column=c2 truncover;
  input x $ y $ @;  put 'L2 ' c1= c2=;
run;

/* DATALINES: the record is an 80-column card */
data _null_;
  file print;
  infile datalines column=c length=l truncover;
  put 'M0 ' _n_= c= l=;
  input a $ @;  put 'M1 ' c= l=;
  input b $ @;  put 'M2 ' c=;
  input d $ @;  put 'M3 ' c=;
  input e $ @;  put 'M4 ' c=;
  input;        put 'M5 ' c=;
datalines;
ab   cde f
 x  yy
q
;
data _null_;
  file print;
  infile datalines dsd column=c truncover;
  input a $ @;       put 'M6 ' c=;
  input b $3. @;     put 'M7 ' c= b=;
  input d $ @;       put 'M8 ' c= d=;
  input e $ 3-4 @;   put 'M9 ' c= e=;
  input g $ @;       put 'M10 ' c=;
  input h $ @;       put 'M11 ' c=;
  input @90 @;       put 'M12 ' c=;
  input i $ @;       put 'M13 ' c=;
datalines;
ab,cde,f
x,,z
;
data _null_;
  file print;
  infile datalines dlm='|' column=c truncover;
  input a $ @;  put 'M14 ' c=;
  input b $ @;  put 'M15 ' c=;
  input d $ @;  put 'M16 ' c=;
  input e $ @;  put 'M17 ' c=;
datalines;
ab|cde|f
x||z
a|b|
;
data _null_;
  file print;
  infile datalines column=c;
  input a $3. @;      put 'M18 ' c=;
  input @5 b $2. @;   put 'M19 ' c=;
  input d $ 9-12 @;   put 'M20 ' c=;
  input @78 e $5. @;  put 'M21 ' c= _n_=;
  input @85 @;        put 'M22 ' c= _n_=;
datalines;
abcdefghij
xyz
12345678901234
;
data _null_;
  file print;
  infile datalines column=c truncover;
  input a $ 1-3 e $ 20-22 @;  put 'M23 ' c=;
  input x $ @;                put 'M24 ' c= x=;
  input @1 y $ z $3. @;       put 'M25 ' c= y= z=;
  input +1 w $ @;             put 'M26 ' c= w=;
datalines;
abcdefghij
xyz
ab
;
data _null_;
  file print;
  infile datalines column=c;
  input x @@; put 'M27 ' x= c=;
datalines;
1 2 3
4 5
;
data _null_;
  file print;
  infile datalines column=c;
  input x y z; put 'M28 ' x= c=;
datalines;
1 2 3
4 5
6
7 8 9
;

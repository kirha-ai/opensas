/* STAT-INPUT-001: the DATA step input pointer after list input, settled by
   real SAS 9.4 runs (2026-11-29; each probe also printed COLUMN=, dropped here
   because opensas does not support COLUMN=). Invented data. Rules:
   - a list read leaves the pointer one column PAST its delimiter (A1, A3, C1,
     C2), at most one past the record end (B2); a following formatted read, +n,
     or held INPUT starts there; `@@` composes (A2, B11);
   - DLM=/DSD: a formatted item reads w columns, delimiters included (A13,
     A14, B8, B9); after it the pointer rests just past the w columns, so under
     DSD an adjacent comma yields an empty field (B6); column input under
     DLM= reads its absolute columns (B10);
   - DATALINES records are 80-column card images: no flow and no MISSOVER
     partial inside column 80 (A16, A17, D4, D6, D7), BZ reads the padding as
     zeros (D5);
   - external files under FLOWOVER: a formatted or column field that does not
     fit in the record goes to the next record and reads its width from
     column 1 (B1, B5, D1, D2, D3, B12); at the last record that is LOST CARD
     and the observation is not written; TRUNCOVER keeps the partial (B2, D8),
     MISSOVER sets it missing (B3); a short last record read with `$20.`
     under FLOWOVER is LOST CARD, 0 observations (E1, no line), TRUNCOVER
     reads it (E2);
   - DLM= over DATALINES flows a formatted field starting past the record end
     (E3: no card-image padding under DLM=); DSD column input leaves the
     pointer ON the next comma, so the following field is empty (E4);
   - DLM= partial field (starts inside, runs past the end): DATALINES read it
     short (F1), an external file flows (F2) and at its last record is LOST
     CARD, 0 observations (G1, no line). */
data a; infile datalines truncover; length role $8;
input x y role $5.; put 'A1 ' x= y= role=;
datalines;
1 2 TRAIN
1 2   TRAIN
1 2
1 2 TR
12 345 ABCDEFG
;
data b; infile datalines;
input x y role $5. @@; put 'A2 ' x= y= role=;
datalines;
1 2 TRAIN 3 4 TESTX
5 6 VALID
;
data c; infile datalines truncover;
input x +1 y 1.; put 'A3 ' x= y=;
datalines;
1 2345
1  2345
;
data d; infile datalines truncover;
input a $ b $3.; put 'A4 ' a= b=;
datalines;
ab cde
ab  cde
;
data e; infile datalines truncover;
input x :8. y $3.; put 'A5 ' x= y=;
datalines;
12 abc
;
data f; infile datalines truncover;
input x @; input y 2.; put 'A6 ' x= y=;
datalines;
7 89
;
data g; infile datalines truncover;
input x y 3.; put 'A7 ' x= y=;
datalines;
1 234
1 2345
;
data i; infile datalines truncover;
input x y 1-2 z; put 'A9 ' x= y= z=;
datalines;
13 4 5
;
data k; infile datalines truncover;
input x @'K' y 2.; put 'A11 ' x= y=;
datalines;
1 K12
1 AK34
;
data m; infile datalines dlm=',' truncover;
input x y role $5.; put 'A13 ' x= y= role=;
datalines;
1,2,TRAIN
1,2,AB,CD
1,,,TRAIN
;
data n; infile datalines dlm=',' dsd truncover;
input x y role $5.; put 'A14 ' x= y= role=;
datalines;
1,2,TRAIN
1,,TRAIN
1,2,AB,CD
"1",2,TRAIN
;
data o; infile datalines dlm=',' truncover;
input x +1 y 1.; put 'A15 ' x= y=;
datalines;
1,2345
;
data q; infile datalines missover;
input x y role $5.; put 'A16 ' x= y= role=;
datalines;
1 2 TR
1 2
;
data r; infile datalines;
input x y role $5.; put 'A17 ' x= y= role=;
datalines;
1 2
TRAIN
;
data s; infile datalines truncover;
input x y $ 5.; put 'A18 ' x= y=;
datalines;
1 2 34567
;
data t; infile datalines truncover;
input x y 2. z; put 'A19 ' x= y= z=;
datalines;
1 2345 6
;
filename f1 temp;
data _null_; file f1;
put '1 2'; put 'TRAIN'; put '1 2 TR'; put '3 4 VALIDX'; put '5 6';
run;
data a; infile f1;
input x y role $5.; put 'B1 ' x= y= role=;
run;
data a; infile f1 truncover;
input x y role $5.; put 'B2 ' x= y= role=;
run;
data a; infile f1 missover;
input x y role $5.; put 'B3 ' x= y= role=;
run;
data a; infile f1 truncover;
input x y +1 z $2.; put 'B4 ' x= y= z=;
run;
data a; infile f1;
input x y z 2.; put 'B5 ' x= y= z=;
run;
data a; infile datalines dsd truncover;
input x d date9. y z $; put 'B6 ' x= d= y= z=;
datalines;
1,01JAN2020,5,q
2,01JAN2020,,q
;
data a; infile datalines dlm=',' truncover;
input x d date9. y z $; put 'B7 ' x= d= y= z=;
datalines;
1,01JAN2020,5,q
2,01JAN2020,,q
;
data a; infile datalines dlm=',' truncover;
input x r $5. y; put 'B8 ' x= r= y=;
datalines;
1,TRAINING,5
;
data a; infile datalines dsd truncover;
input x r $5. y; put 'B9 ' x= r= y=;
datalines;
1,"AB",7
1,TRAINING,5
;
data a; infile datalines dlm=',' truncover;
input x y 3-4 z; put 'B10 ' x= y= z=;
datalines;
1,23,5
;
data a; infile datalines dlm=',';
input x y role $5. @@; put 'B11 ' x= y= role=;
datalines;
1,2,TRAIN,3,4,TESTX
;
filename f2 temp;
data _null_; file f2; put '1,2'; put 'TRAIN,9'; run;
data a; infile f2 dlm=',';
input x y role $5.; put 'B12 ' x= y= role=;
run;
data a; infile f2 dlm=',' truncover;
input x y role $5.; put 'B13 ' x= y= role=;
run;
data a; infile f1 truncover;
input x @; input y 2. @; input z $3.; put 'B15 ' x= y= z=;
run;
data _null_; infile datalines;
  input st $ +3 rest $5.; put 'C1 ' st= rest=;
datalines;
NY 12345
;
data ctrl; infile datalines;
  input a +2 b; put 'C2 ' a= b=;
  datalines;
1  22
;
data _null_; infile datalines;
  input a +1 b; put 'C3 ' a= b=;
  datalines;
1 22
;
filename f3 temp;
data _null_; file f3; put '12345'; put '67890abcd'; put '12'; put 'abcdef'; run;
data _null_; infile f3;
  input x 1-2 y $ 3-7; put 'D1 ' x= y=;
run;
data _null_; infile f3;
  input @3 y $5.; put 'D2 ' y=;
run;
data _null_; infile f3;
  input x 1-2 y $ 5-6; put 'D3 ' x= y=;
run;
data _null_; infile datalines missover;
  input x 1-2 y $ 3-7; put 'D4 ' x= y=;
datalines;
12345
;
data _null_; infile datalines;
  input x $ y bz4.; put 'D5 ' x= y=;
datalines;
1 2
;
data _null_; infile datalines;
  input x 1-2 y $ 5-6; put 'D6 ' x= y=;
datalines;
12
ab
;
data _null_; infile datalines;
  input x y 3.; put 'D7 ' x= y=;
datalines;
1
234
;
data _null_; infile f3 truncover;
  input x 1-2 y $ 3-7; put 'D8 ' x= y=;
run;
filename piomf temp;
data _null_; file piomf; put "via fileref"; run;
data back; infile piomf; input line $20.; put 'E1 ' line=; run;
data back2; infile piomf truncover; input line $20.; put 'E2 ' line=; run;
data g1; infile datalines dlm=','; input x y role $5.; put 'E3 ' x= y= role=;
datalines;
1,2
3,4,ABCDE
;
data g2; infile datalines dsd; input x y 3-4 z; put 'E4 ' x= y= z=;
datalines;
1,23,5
;
data g1; infile datalines dlm=','; input x y role $5.; put 'F1 ' x= y= role=;
datalines;
1,2,AB
3,4,ABCDE
;
filename f6 temp;
data _null_; file f6; put '1,2,AB'; put '3,4,ABCDE'; run;
data g2; infile f6 dlm=','; input x y role $5.; put 'F2 ' x= y= role=;
run;
filename f7 temp;
data _null_; file f7; put '1,2,AB'; run;
data g3; infile f7 dlm=','; input x y role $5.; put 'G1 ' x= y= role=; run;

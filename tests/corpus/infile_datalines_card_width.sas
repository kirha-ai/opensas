/* BUG-putfilemore: an instream (DATALINES/CARDS) record is an 80-column
   card image. _INFILE_ holds it padded with blanks to the card width: 80, or
   the longest record read so far rounded up to a multiple of 80. LENGTHC
   reports that width, LENGTH the text. After `_infile_ = v` the buffer takes
   v's length, and a later record no longer than that pads only to it.
   A formatted read inside the card never trips STOPOVER. External files keep
   the record as read. Expected values from SAS 9.4. */
data _null_;
  infile datalines truncover;
  input;
  l = lengthc(_infile_);
  m = length(_infile_);
  put "D " l= m= "[" _infile_ "]";
datalines;
abc
abcdefghij
;
run;

data _null_;
  input a $3. @;
  l = lengthc(_infile_);
  put "H " l= "[" _infile_ "]";
cards;
abc
;
run;

data _null_;
  infile datalines;
  input;
  l = lengthc(_infile_);
  put "B " l=;
datalines;
abc
yyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyyy
zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz
wwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwwww
abc
;
run;

data _null_;
  infile datalines;
  input;
  if _n_ = 1 then _infile_ = 'Q';
  l = lengthc(_infile_);
  put "R " _n_= l= "[" _infile_ "]";
datalines;
aaa
bbb
;
run;

data _null_;
  infile datalines;
  input a $1.;
  _infile_ = 'XXXXX';
  input b $1.;
  l = lengthc(_infile_);
  put "A1 " l= "[" _infile_ "]";
datalines;
a
bb
;
run;

data _null_;
  infile datalines;
  input a $1.;
  _infile_ = 'X';
  input b $1.;
  l = lengthc(_infile_);
  put "A2 " l= "[" _infile_ "]";
datalines;
a
bbb
;
run;

data _null_;
  infile datalines stopover;
  input a $2. b $4.;
  put "S a=[" a "] b=[" b "]";
datalines;
AB
CDEFGH
;
run;

filename ext temp;
data _null_;
  file ext;
  put 'abc';
  put 'xy   ';
run;
data _null_;
  infile ext;
  input;
  l = lengthc(_infile_);
  put "E " l= "[" _infile_ "]";
run;

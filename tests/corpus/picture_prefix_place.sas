/* BUG-pictureprefix: PICTURE placement as SAS 9.4 writes it (every line
   checked against a SAS 9.4 run). The significant part starts at the
   leftmost digit (a value digit, or a zero forced by a nonzero selector);
   template characters left of it are dropped. PREFIX sits against it and
   PREFIX + significant part right-aligns in the width: shorter pads with
   blanks, longer keeps the rightmost characters (prefix cut first, then
   high digits). Digits beyond the selector count are dropped before
   picturing; zero under an all-'0' template is a blank field. The DEFAULT
   width is the template length, plus the prefix length only when the prefix
   is longer than 2 characters. Columns: width-less, 6, 9, 12. */
proc format;
  picture pic1x low-<0='009.9%' (prefix='-' mult=1000) other='009.9%';
  picture pic2x other='00009' (prefix='$');
  picture pic3x other='99999' (prefix='$');
  picture pic4x other='0009' (prefix='USD ');
  picture pic5x other='000,009' (prefix='$');
  picture pic6x other='000,000' (prefix='$');
  picture pic7x low-<0='009' (prefix='-') other='009';
  picture pic8x other='0000';
  picture pic10x other='9.99' (prefix='$');
  picture pic11x other='0.99' (prefix='$');
  picture pic12x other='00,009.99' (prefix='-$');
  picture pic14x other='099,999' (prefix='$');
  picture pic15x other='0000' (prefix='ABCDE');
run;
data t;
  length f $8;
  input f $ x;
  datalines;
pic1x -0.5
pic1x -0.05
pic1x -12.3456
pic1x -123.456
pic1x 0.5
pic2x 5
pic2x 12345
pic2x 123456
pic2x 0
pic3x 5
pic3x 0
pic4x 5
pic4x 1234
pic4x 12345
pic5x 5
pic5x 1234
pic5x 0
pic5x 123456
pic6x 5
pic6x 1234
pic6x 0
pic7x -5
pic7x -123
pic7x 5
pic8x 0
pic8x 12
pic10x 0.5
pic10x 12.5
pic11x 0.5
pic11x 0.05
pic12x 5
pic12x 1234.5
pic12x 12345.67
pic14x 5
pic14x 12345
pic15x 7
;
run;
data _null_;
  set t;
  length a b c d $20;
  a = putn(x, cats(f,'.'));
  b = putn(x, cats(f,'6.'));
  c = putn(x, cats(f,'9.'));
  d = putn(x, cats(f,'12.'));
  put f $5. x best10. ' |' a $char20. '|' b $char20. '|' c $char20. '|' d $char20. '|';
run;

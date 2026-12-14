/* A blank-only search argument is searched for, not trimmed away: INDEX, FIND,
   COUNT and the other searching functions see the blanks, including the padding
   of a variable narrower than its declared width. INDEXW ignores the leading and
   trailing delimiters of its excerpt. */
data _null_;
  length w $10 b $3 v $5 e $1;
  s = "ab cd"; w = "ab cd"; b = " "; v = "cat"; e = " ";
  i1 = index(s, " "); i2 = index("abc", " "); i3 = index(s, "   "); i4 = index("ab   cd", "   ");
  i5 = index(w, "   "); i6 = index(w, b); i7 = index(v, " "); i8 = index(e, e); i9 = index(s, "b c");
  i10 = index("abc", trimn("")); i11 = indexc(v, " "); i12 = index(s, "");
  put i1= i2= i3= i4= i5= i6= i7= i8= i9= i10= i11= i12=;
  f1 = find(w, "   "); f2 = find(w, b); f3 = find(v, " "); f4 = find(w, " ", "t");
  c1 = count(w, " "); c2 = count(w, "  "); c3 = countc(w, " "); c4 = countc(w, b); c5 = findc(v, " ");
  put f1= f2= f3= f4= c1= c2= c3= c4= c5=;
  x1 = indexw(s, " "); x2 = indexw("a b", "a "); x3 = indexw("ab cd", " cd"); x4 = indexw("a b c", " b ");
  x5 = indexw("  ", ""); x6 = indexw("ab", "   "); x7 = indexw("x,ab", ",ab,", ","); x8 = indexw(",,", ",", ",");
  x9 = indexw("a, ,b", " ", ",");
  put x1= x2= x3= x4= x5= x6= x7= x8= x9=;
  y1 = findw(w, " "); y2 = findw("a  b", " "); y3 = findw("  ", "  "); y4 = findw("ab  ", " ");
  y5 = findw("x  ", " ", " ", "e"); y6 = findw("ab cd   ", " ", 7);
  put y1= y2= y3= y4= y5= y6=;
  length t $12;
  t = tranwrd(v, " ", "_"); put t=;
  t = transtrn(v, " ", "_"); put t=;
  t = translate(v, "_", " "); put t=;
  t = tranwrd("abc", "b", ""); put t=;
run;

data d;
  length x $5 n 8;
  x = "cat"; n = 1; output;
  x = "ab cd"; n = 2; output;
  x = "abcde"; n = 3; output;
run;
data _null_; set d; where x contains " "; put "where statement: " n=; run;
data _null_; set d(where=(x contains " ")); put "where option: " n=; run;

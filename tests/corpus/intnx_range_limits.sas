/* BUG-datefnshift: INTNX/INTCK at the ends of the SAS date range, 01JAN1582
   and 31DEC20000 (every expected value from SAS 9.4 M9). No ISO year before
   1582 or after 20000 has a start; the ISO year 1582 starts on 11JAN1582, a
   week after its first Monday; SAME needs the start of the interval the start
   value is in; a continuous count needs the interval of the last anniversary
   to start inside the range and the interval after the one TO is in to start
   inside it. Invented data. */
options nodate nonumber ls=200 ps=max;
data _null_; file print;
  length iv $10;
  do iv = 'yearv', 'yearv2', 'yearv.2', 'weekv', 'year', 'week', 'month', 'r445yr';
    do x = -138061, -138060, -138058, -138055, -138051, -138050, -138044, -137700, -137687, 6589335, 6589334, 6589333, 6589328, 6588977, 6588971, 6588970, 6588969, 6588964, 6588600;
      b0 = intnx(iv, x, 0); m0 = intnx(iv, x, 0, 'm'); e0 = intnx(iv, x, 0, 'e'); s0 = intnx(iv, x, 0, 's');
      b1 = intnx(iv, x, 1); e1 = intnx(iv, x, 1, 'e'); s1 = intnx(iv, x, 1, 's'); bm = intnx(iv, x, -1); sm = intnx(iv, x, -1, 's');
      d = intck(iv, 0, x); c = intck(iv, 0, x, 'c'); c2 = intck(iv, x, 0, 'c');
      put iv $10. x 9. b0 9. m0 9. e0 9. s0 9. b1 9. e1 9. s1 9. bm 9. sm 9. d 8. c 8. c2 8.;
    end;
  end;
run;

/* BUG-datefnshift: INTNX/INTCK when a value is within rounding distance of a
   unit boundary, and time intervals beyond 1e13 seconds. Every expected value
   is from SAS 9.4 M9. BEGINNING/MIDDLE/END place the start with a fuzzed floor
   (1e-12); SAME re-attaches the offset in floating point and pulls a date back
   to the last day when the rounded sum passes it; a negative datetime is
   pulled back the same way, a positive one is not. Time intervals are computed
   in floating point without a range limit; the increment and a continuous
   count are limited to 2**53. Invented data. */
options nodate nonumber ls=200 ps=max;
data _null_; file print;
  length iv $12;
  * fuzzed floor for BEGINNING and END, plain floor for SAME and INTCK;
  do iv = 'day', 'month', 'tenday', 'week', 'dtday', 'dtmonth', 'hour';
    do x = -1e-13, -1e-12, -1e-11, 101 - 1e-12, 101 - 1e-11;
      b1 = intnx(iv, x, 1); e1 = intnx(iv, x, 1, 'e'); s400 = intnx(iv, x, 400, 's'); s1200 = intnx(iv, x, 1200, 's'); sm = intnx(iv, x, -3000, 's');
      d = intck(iv, x, 30000); c = intck(iv, x, 30000, 'c'); c2 = intck(iv, 30000.5, x, 'c');
      put iv $8. x best8. +1 b1 best8. +1 e1 best8. +1 s400 best16. +1 s1200 best16. +1 sm best16. +1 d best6. +1 c best6. +1 c2 best6.;
    end;
  end;
  * a datetime just below midnight: pulled back only when it is negative;
  do x = -1e-9, -1e-7, -1e-6, 86400 - 1e-9, 8726400 - 1e-9;
    a1 = intnx('dtday', x, 400, 's'); a2 = intnx('dtyear', x, 1, 's'); a3 = intnx('dttenday', x, 1, 's'); a4 = intnx('dtmonth', x, 400, 's');
    k1 = intck('dtmonth', x, 1894718849.74, 'c'); k2 = intck('dthour', x, 1894718849.74, 'c'); k3 = intck('dtsecond', x, 1894718849.74, 'c');
    put x best12. +1 a1 best16. +1 a2 best16. +1 a3 best14. +1 a4 best16. +1 k1 best10. +1 k2 best10. +1 k3 best10.;
  end;
  * time intervals have no range limit;
  do iv = 'hour', 'minute15', 'second30.11', 'dtsecond';
    do x = 0.75, 1e13 + 1, 12345678901234.5, 1e15 + 1, -1e14;
      b = intnx(iv, x, 1); m = intnx(iv, x, 1, 'm'); e = intnx(iv, x, 1, 'e'); s = intnx(iv, x, -1, 's'); big = intnx(iv, x, 1e9, 's');
      d = intck(iv, 0, x); c = intck(iv, 1894715249.75, x, 'c');
      put iv $12. x best18. +1 b best18. +1 m best18. +1 e best18. +1 s best18. +1 big best20. +1 d best18. +1 c best18.;
    end;
  end;
  * the increment and a continuous count stop at 2**53;
  n1 = intnx('second', 0, 9007199254740992); n2 = intnx('second', 0, 9007199254740994); n3 = intnx('hour', 21929, 9007199254740992);
  n4 = intck('second', 0, 1e17); n5 = intck('second', 0, 1e17, 'c'); n6 = intck('second30.11', 0.75, 1e17, 'c'); n7 = intnx('hour', 1e300, 0); n8 = intnx('hour', 1e300, 0, 's'); n9 = intck('hour', 0, 1e300);
  put 'n ' n1 best20. +1 n2 best4. +1 n3 best22. +1 n4 best20. +1 n5 best4. +1 n6 best20. +1 n7 best8. +1 n8 best4. +1 n9 best4.;
  * YEARV measures the fraction from the Monday of the week;
  y1 = intnx('yearv', 1e-9, 0, 's'); y2 = intnx('yearv', 101 - 1e-13, 12, 's'); y3 = intnx('yearv', 21929.25, 1, 's');
  put 'y ' y1 best20. +1 y2 best8. +1 y3 best10.;
run;

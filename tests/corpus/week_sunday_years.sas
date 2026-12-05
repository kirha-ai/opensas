/* BUG-datefnshift: WEEK, every expected value from SAS 9.4 M9. The U (default)
   week 1 starts on the first Sunday, also in a year that starts on one (2012,
   2017, 2023); a fraction is cut off, not rounded; past 28 February of 8000 and
   20000, which have no 29 February, SAS counts the day of the year on the
   Gregorian calendar, and 8000 has 53 ISO weeks. Invented data. */
options nodate nonumber ls=100 ps=max;
data _null_; file print;
  do y = 2012, 2017, 2023, 2024, 2025, 4001;
    do d = mdy(1,1,y), mdy(1,2,y), mdy(1,7,y), mdy(1,8,y), mdy(7,1,y), mdy(12,31,y);
      u = week(d); w = week(d, 'w'); v = week(d, 'v');
      put d date9. +1 u= w= v=;
    end;
  end;
  do y = 7999, 8000, 8001, 19999, 20000;
    do d = mdy(1,1,y), mdy(2,28,y), mdy(3,1,y), mdy(12,31,y);
      u = week(d, 'u'); w = week(d, 'w'); v = week(d, 'v');
      put y= d= u= w= v=;
    end;
  end;
  x = '31dec2022'd + 0.7;
  u = week(x); w = week(x, 'w'); v = week(x, 'v');
  put u= w= v=;
run;

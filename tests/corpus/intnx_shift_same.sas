/* BUG-datefnshift: INTNX/INTCK interval rules, every expected value from
   SAS 9.4 M9. Units are counted from 01JAN1960 (QTR3, YEAR3, WEEKDAY3). SAME
   alignment advances n intervals of units and keeps the offset inside the unit
   (month, half month, ten-day period, working day), clamped, whatever the
   multiplier or shift index. A shift index beyond the interval is invalid.
   SAME returns the fraction of the start value. Results outside
   01JAN1582..31DEC20000 are missing. Continuous INTCK orders the two values
   with their fractions. Invented data. */
data _null_; file print;
  length iv $14;
  d = '15JAN2020'd; sat = '29FEB2020'd;
  do iv = 'year.3', 'month2.2', 'year2.13', 'qtr3', 'year3', 'semiyear3.5', 'tenday', 'tenday3.3',
          'semimonth', 'semimonth4.3', 'yearv', 'yearv2', 'yearv.2', 'weekv.3', 'week2.4',
          'weekday', 'weekday3', 'weekday3.2', 'weekday17w2', 'weekday1234w', 'weekday5.5',
          'month.2', 'day.2', 'week.8', 'year.13', 'weekday.2', 'month0';
    do start = d, sat, '31JAN2020'd, '31DEC2019'd, '31DEC1959'd;
      b0 = intnx(iv, start, 0); m0 = intnx(iv, start, 0, 'm'); e1 = intnx(iv, start, 1, 'e');
      s0 = intnx(iv, start, 0, 's'); s1 = intnx(iv, start, 1, 's'); sm = intnx(iv, start, -3, 's');
      c1 = intck(iv, start, '16MAR2021'd); c2 = intck(iv, start, '16MAR2021'd, 'c'); c3 = intck(iv, start, '28FEB2019'd, 'c');
      put iv start b0 m0 e1 s0 s1 sm c1 c2 c3;
    end;
  end;
  do iv = 'dtmonth2.2', 'dtyear.3', 'dtweekday3', 'dtsemimonth', 'hour6.3', 'hour.2', 'minute15';
    do start = dhms(d, 13, 47, 29), dhms('31JAN2020'd, 23, 59, 59);
      b0 = intnx(iv, start, 0); m0 = intnx(iv, start, 0, 'm'); e1 = intnx(iv, start, 1, 'e');
      s1 = intnx(iv, start, 1, 's'); sm = intnx(iv, start, -3, 's');
      c2 = intck(iv, start, dhms('29FEB2020'd, 23, 59, 58), 'c'); c3 = intck(iv, start, dhms('29FEB2020'd, 23, 59, 59), 'c');
      put iv start b0 m0 e1 s1 sm c2 c3;
    end;
  end;
  * fractional start values: SAME keeps the fraction unless the day is clamped;
  f1 = intnx('month', 21929.2, 0, 's'); f2 = intnx('second', 100.75, 1, 's'); f3 = intnx('day', 21929.5, 1, 's');
  f4 = intnx('hour', 3700.5, 1, 's'); f5 = intnx('month', 21929.2, 0); f6 = intnx('qtr', -0.5, 1, 's');
  f7 = intnx('qtr', -0.5, -2, 's'); f8 = intnx('tenday', -0.5, 1, 's'); f9 = intnx('weekday3', 21975.25, 1, 's');
  put f1= f2= f3= f4= f5= f6= f7= f8= f9=;
  * continuous INTCK compares the fractions too;
  k1 = intck('day', 21929.9999, 21931.9, 'c'); k2 = intck('day', 21929.5, 21931.9, 'c'); k3 = intck('day', 21929.9999, 21931.9);
  k4 = intck('second', 100.9, 101.1, 'c'); k5 = intck('weekday', 21975.25, 22000.5, 'c'); k6 = intck('month', 21929.5, 21960.3, 'c');
  put k1= k2= k3= k4= k5= k6=;
  * outside 01JAN1582..31DEC20000 the result is missing (SAS notes an invalid argument);
  o1 = intnx('month', d, 1e10); o2 = intnx('day', 0, 6589335); o3 = intnx('day', 0, 6589336); o4 = intnx('day', 0, -138061);
  o5 = intnx('day', 0, -138062); o6 = intnx('day', 0, 6589335, 's'); o7 = intnx('day', 0, -138062, 'e'); o8 = intck('day', 0, 6589336);
  o9 = intck('day3', 0, -138061, 'c'); o10 = intck('month', 0, -138061, 'c');
  put o1= o2= o3= o4= o5= o6= o7= o8= o9= o10=;
  t1 = inttest('month2.2'); t2 = inttest('month2.3'); t3 = inttest('weekday17w2.2'); t4 = inttest('hour.2'); t5 = inttest('yearv.52'); t6 = inttest('yearv.53');
  put t1= t2= t3= t4= t5= t6=;
run;

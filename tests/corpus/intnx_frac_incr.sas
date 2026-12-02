* BUG-intnxfracincr: a non-integer INTNX increment counts as FLOOR(increment),
  the fuzzed SAS FLOOR = floor(increment + 1E-12), for every alignment and for
  date, datetime and time intervals alike. The Functions Reference (INTNX,
  p.1090) only says that the increment is an integer. Expected values are from
  SAS 9.4 M9. Invented data.;
data _null_;
  length iv $12 al $1;
  array res[13] r1-r13;
  d = '15JAN2020'd;            * a Wednesday;
  t = hms(13, 47, 29);
  dt = dhms(d, 13, 47, 29);
  do iv = 'day', 'week', 'week.3', 'week2', 'weekday', 'weekday17w', 'tenday',
          'semimonth', 'month', 'month2.2', 'qtr', 'semiyear', 'year', 'year.3',
          'year2.13', 'dtday', 'dtweek', 'dtweekday', 'dtmonth', 'dtyear',
          'dthour', 'dtminute', 'dtsecond', 'hour', 'hour2', 'hour6.3',
          'minute15', 'second';
    do al = 'b', 'm', 'e', 's';
      * SAME on a shifted interval is a separate known difference, not pinned here;
      if al = 's' and iv in ('month2.2', 'year.3', 'year2.13') then continue;
      i = 0;
      do n = -2.5, -2.0000000001, -2, -1.0000000000001, -0.5, -1e-13, 0,
             0.7, 0.9999999999, 0.9999999999999, 1, 1.9, 2.5;
        i + 1;
        if upcase(substr(iv, 1, 2)) = 'DT' then res[i] = intnx(iv, dt, n, al);
        else if iv in ('hour', 'hour2', 'hour6.3', 'minute15', 'second') then res[i] = intnx(iv, t, n, al);
        else res[i] = intnx(iv, d, n, al);
      end;
      * increments -2.5 to 0, then 0.7 to 2.5;
      put iv al 'lo ' r1-r7;
      put iv al 'hi ' r8-r13;
    end;
  end;
  * time intervals on a datetime start, default alignment;
  h1 = intnx('hour', dt, -0.5); h2 = intnx('minute', dt, 0.7); h3 = intnx('second', dt, -1.9);
  put h1= h2= h3=;
  * the fuzz is additive: floor(x + 1E-12), so exactly 1E-12 below still counts;
  do x = -1.01e-12, -1e-12, 1e-12, 1 - 1.01e-12, 1 - 1e-12, 1000 - 1.1e-12, 1000 - 1.01e-12;
    r = intnx('day', 0, x); m = intck('month', 0, intnx('month', 0, x)); s = intnx('second', 0, x);
    put x hex16. +1 r m s;
  end;
  * the macro path shares the rule;
  s1 = %sysfunc(intnx(month, '15JAN2020'd, -0.5));
  s2 = %sysfunc(intnx(month, '15JAN2020'd, 0.7));
  s3 = %sysfunc(intnx(month, '15JAN2020'd, -1.9));
  put s1= s2= s3=;
run;

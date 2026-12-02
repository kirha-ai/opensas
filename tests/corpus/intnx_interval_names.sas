/* BUG-intervalnames: the interval names SAS 9.4 M9 takes (every expected
   value from SAS). Aliases (MONTHS, MONTHLY, MON, YR, ANNUAL, QTRLY, HR, ...)
   and the retail calendars R445/R454/R544 YR/QTR/MON (the ISO year cut into
   4-4-5, 4-5-4 or 5-4-4 week months) are intervals; WEEKU, WEEKW, QTRV, MO,
   WK, TENDAYS, BIWEEKLY, FORTNIGHT are not. INTTEST reads the first word
   only. Invented data. */
options nodate nonumber ls=160 ps=max;
data _null_; file print;
  length iv $14;
  do iv = 'months', 'monthly', 'mon', 'days', 'daily', 'weeks', 'weekly', 'years', 'yearly', 'annual', 'annually', 'yr',
          'qtrs', 'quarters', 'quarterly', 'qtrly', 'semiyears', 'semiannual', 'semiyearly', 'semimonths', 'semimonthly', 'semimon',
          'weekdays', 'weekdays17w', 'weekdays3', 'months2', 'monthly2', 'weekly.2', 'weekly2.3', 'quarters2', 'week53', 'mon th', 'month x',
          'weeku', 'weekw', 'qtrv', 'mo', 'wk', 'tendays', 'biweekly', 'bimonthly', 'fortnight', 'decade', 'monthl', 'month2s', 'monthly.2', 'yearvs', 'm';
    b = intnx(iv, '15JAN2020'd, 1); s = intnx(iv, '15JAN2020'd, 1, 's'); e = intnx(iv, '15JAN2020'd, 0, 'e'); c = intck(iv, '15JAN2020'd, '26MAR2020'd); t = inttest(iv);
    put iv $14. b 8. s 8. e 8. c 6. t 3.;
  end;
  do iv = 'hours', 'hourly', 'hr', 'minutes', 'min', 'seconds', 'sec', 'hours2.2', 'dtmonths', 'dtmon', 'dtyears', 'dtdaily', 'dtweekdays', 'dtquarterly', 'dthourly', 'dtr445yr', 'secondly', 'minutely', 'dtweeku';
    b = intnx(iv, '15JAN2020:13:47:29'dt, 1); s = intnx(iv, '15JAN2020:13:47:29'dt, 1, 's'); c = intck(iv, '15JAN2020:13:47:29'dt, '17MAR2020:00:00:00'dt); t = inttest(iv);
    put iv $14. b 12. s 12. c 9. t 3.;
  end;
  do iv = 'r445yr', 'r445qtr', 'r445mon', 'r454yr', 'r454qtr', 'r454mon', 'r544yr', 'r544qtr', 'r544mon', 'r445yr2', 'r445yr.5', 'r445qtr2.3', 'r445mon3', 'r445mon.2', 'r445qtr.4', 'r445yr.13', 'r455mon', 'r445';
    do d = '15JAN2020'd, '31DEC2019'd, '03JAN2021'd, '04JAN2021'd, '28DEC2015'd, '01JAN1960'd;
      b0 = intnx(iv, d, 0); e0 = intnx(iv, d, 0, 'e'); m0 = intnx(iv, d, 0, 'm'); s1 = intnx(iv, d, 1, 's'); s2 = intnx(iv, d, -3, 's'); b5 = intnx(iv, d, 5);
      c1 = intck(iv, d, '16MAR2021'd); c2 = intck(iv, d, '16MAR2021'd, 'c'); c3 = intck(iv, d, '28FEB2011'd, 'c');
      put iv $12. d 6. b0 7. e0 7. m0 7. s1 7. s2 7. b5 7. c1 5. c2 5. c3 5.;
    end;
  end;
  do k = -3 to 40;
    h1 = intnx('r445mon', '15JAN2010'd, k); h2 = intnx('r454mon', '15JAN2010'd, k); h3 = intnx('r544mon', '15JAN2010'd, k); h4 = intnx('r445qtr', '15JAN2010'd, k);
    put k 4. h1 7. h2 7. h3 7. h4 7.;
  end;
run;

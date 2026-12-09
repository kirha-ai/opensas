/* BUG-datefnshift: date, datetime and year arguments, every expected value from
   SAS 9.4 M9. Outside 01JAN1582..31DEC20000 the functions and informats give a
   missing value; a year of 0..99 in MDY and its family is a two-digit year; a
   fraction is cut off; TIMEPART of a negative datetime within rounding distance
   of midnight is 0. Invented data. */
options nodate nonumber ls=120 ps=max yearcutoff=1940;
data _null_; file print;
  do d = -138062, -138061, 6589335.5, 6589336, -1e9;
    if d ne -138061 then do; wd = weekday(d); put "wd " wd=; end;
    y = year(d); m = month(d); dd = day(d); q = qtr(d); w = week(d, 'v'); j = juldate7(d);
    put d= best12. y= m= dd= q= w= j=;
  end;
  do x = -11928470401, -11928470400, 569318630399, 569318630400, 1e12, 100000;
    h = hour(x); m = minute(x); s = second(x); dp = datepart(x); tp = timepart(x);
    put x= best20. h= m= s= dp= tp=;
  end;
  do x = -1e-6, -1e-7, -0.25, 8640000.125;
    tp = timepart(x); put x= best20. tp= best32.;
  end;
run;
data _null_; file print;
  do y = -1, -0.5, 0, 0.5, 25, 39, 40, 99, 99.5, 100, 1581, 1582, 1582.5, 20000, 20001;
    a = mdy(1, 1, y); b = yyq(y, 1); c = holiday('christmas', y); d = holidayny('christmas', y); e = nwkdom(1, 1, 1, y);
    put y= a= b= c= d= e=;
  end;
  do j = 1, 50001, 99365.5, 100001, 1581365, 1582001, 2020001.6, 20000365;
    d = datejul(j); put j= d=;
  end;
  do q = 0.5, 1, 1.4, 2.5, 3.99, 4.5, 5; a = yyq(2020, q); put q= a=; end;
run;
data _null_; file print;
  do d = -138062, -138061.5, -138061, 6589335.9, 6589336;
    a = dhms(d, 1, 0, 0); b = yrdif(d, 0, 'act/act'); c = datdif(0, d, '30/360'); e = holidaytest('christmas', d);
    put d= best12. a= b= best12. c= e=;
  end;
  a = holidaytest('christmas', '25dec2020'd); b = holidaytest('christmas', '25dec2020'd + 0.5);
  c = holidayck('christmas', '01jan2020'd + 0.5, '25dec2020'd); d = holidayck('christmas', -200000, 0);
  put a= b= c= d=;
  x = '31dec2022'd + 0.7; u = week(x); j = juldate(x); put u= j=;
run;
data _null_; file print;
  a = input('01jan1581:00:00:00', datetime20.); b = input('31dec20000:23:59:59', datetime21.);
  c = input('20001-01-01', e8601da10.); d = input('01/01/1581', mmddyy10.); e = input('1581001', julian7.);
  f = input('1581Q1', yyq6.); g = input('JAN1581', monyy7.); h = input('01jan20001', date10.);
  i = input('1581-01-01T00:00:00', e8601dt19.); j = input('1582-01-01', anydtdte10.); k = input('31dec20000', date10.);
  put a= b= c= d= e= f= g= h= i= j= k=;
  l = input('1jan100', date7.); m = input('01/01/0050', mmddyy10.); put l= m=;
  x = '01jan1582'd; y = '31dec20000'd; z = '31dec20000:23:59:59'dt; put x= y= z=;
run;

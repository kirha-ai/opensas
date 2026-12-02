/* BUG-leap4000: the SAS calendar has no 29 February in 4000, 8000, 12000,
   16000 and 20000 (every expected value from SAS 9.4 M9). Functions,
   informats, date literals, formats and datetimes agree; YRDIF and DATDIF on
   the ACT bases still count the Gregorian days. Invented data. */
options nodate nonumber ls=160 ps=max;
data _null_; file print;
  do yy = 2000, 3600, 4000, 4400, 8000, 12000, 16000, 20000, 1900;
    d1 = mdy(2,28,yy); d2 = mdy(2,29,yy); d3 = mdy(3,1,yy); d4 = mdy(12,31,yy);
    y1 = year(d1 + 1); m1 = month(d1 + 1); dd1 = day(d1 + 1); w = weekday(d3); j = juldate7(d3); q = datejul(yy*1000 + 366);
    n1 = intck('day', d1, d3); n2 = d4 - mdy(1,1,yy); e = intnx('month', mdy(2,1,yy), 0, 'e');
    put yy 6. d1 9. d2 9. d3 9. d4 9. y1 6. m1 3. dd1 3. w 2. j 10. q 9. n1 3. n2 4. e 9.;
  end;
  do yy = 2000, 4000, 4400, 8000;
    do dd = mdy(2,28,yy), mdy(2,28,yy) + 1, mdy(12,31,yy);
      dt = dhms(dd, 1, 2, 3); dp = datepart(dt);
      put dd 8. +1 dd date9. +1 dd yymmdd10. +1 dd mmddyy10. +1 dd worddate18. +1 dd weekdate29. +1 dt datetime20. +1 dd julian7. +1 dd monyy7. +1 dd e8601da10. +1 dd downame9. +1 dp 8.;
    end;
  end;
  v1 = input('29FEB4000', ?? date9.); v2 = input('01MAR4000', ?? date9.); v3 = input('4000-02-29', ?? yymmdd10.); v4 = input('4000-03-01', ?? yymmdd10.);
  v5 = input('29FEB4000:00:00:00', ?? datetime18.); v6 = input('01MAR4000:00:00:00', ?? datetime18.); v7 = input('29FEB8000', ?? date9.); v8 = input('29FEB4400', ?? date9.);
  v9 = input('02/29/4000', ?? mmddyy10.); v10 = input('4000060', ?? julian7.); v11 = input('4000366', ?? julian7.); v12 = input('4000365', ?? julian7.);
  v13 = '01MAR4000'd; v14 = '28FEB4000'd; v15 = '31DEC8000'd; v16 = '01MAR4000:00:00:00'dt; v17 = '31DEC19999'd; v18 = '31DEC20000'd;
  put v1 9. v2 9. v3 9. v4 9. v5 13. v6 13. v7 9. v8 9. v9 9. v10 9. v11 9. v12 9.;
  put v13 9. v14 9. v15 9. v16 13. v17 9. v18 9.;
  * YRDIF and DATDIF: the ACT bases count the Gregorian days, AGE uses the SAS dates;
  k1 = yrdif(mdy(1,1,4000), mdy(12,31,4000), 'act/act'); k2 = yrdif(mdy(1,1,4000), mdy(12,31,4000), 'act/365'); k3 = yrdif(mdy(1,1,4000), mdy(12,31,4000), 'act/360');
  k4 = yrdif(mdy(1,1,4000), mdy(12,31,4000), '30/360'); k5 = yrdif(mdy(1,1,4000), mdy(12,31,4000), 'age'); k6 = datdif(mdy(1,1,4000), mdy(1,1,4001), 'act/act');
  k7 = datdif(mdy(2,28,4000), mdy(3,1,4000), 'act/act'); k8 = mdy(3,1,4000) - mdy(2,28,4000); k9 = yrdif(mdy(2,29,3996), mdy(2,28,4000), 'age');
  k10 = yrdif(mdy(3,1,4000), mdy(3,1,4001), 'act/act'); k11 = yrdif(mdy(6,1,3990), mdy(6,1,4010), 'act/365'); k12 = datdif(mdy(1,1,4000), mdy(1,1,4001), '30/360');
  put k1 12.9 k2 12.9 k3 12.9 k4 12.9 k5 12.9 k6 6. k7 4. k8 4. k9 12.9 k10 12.9 k11 13.9 k12 6.;
  i1 = intnx('month', mdy(1,31,4000), 1, 's'); i2 = intnx('year', mdy(2,1,4000), 1, 's'); i3 = intck('month', 0, mdy(3,1,4000)); i4 = intnx('month99999', 21929, 1);
  i5 = intnx('weekday', mdy(2,28,4000), 1); i6 = nwkdom(5, 1, 2, 4000); i7 = holiday('easter', 4000); i8 = intnx('dtmonth', dhms(mdy(3,1,4000),0,0,0) - 1, 0); i9 = intnx('day', 0, 6589335); i10 = intnx('year', 21929, 17980, 'e');
  put i1 9. i2 9. i3 7. i4 9. i5 9. i6 9. i7 9. i8 13. i9 9. i10 9.;
run;

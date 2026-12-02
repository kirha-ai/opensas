/* BUG-datefnshift: TIMEVALUE and SAVINGS, every expected value from SAS 9.4
   M9. Compounding periods are the calendar intervals; a partial period at
   either end earns simple interest; the rate per period is the rate divided by
   the number of interval starts in the year of the earlier date (DAY: 365);
   a rate change inside a period adds, it does not compound; an out-of-range
   rate is ignored; a shift index s acts as s-1; SAVINGS makes ceil(number)
   deposits, the later ones at interval starts. Invented data. */
options nodate nonumber ls=200 ps=max;
data _null_; file print;
  length iv $12 dv $12;
  do iv = 'MONTH', 'QTR', 'QUARTER', 'SEMIYEAR', 'YEAR', 'DAY', 'DAY3', 'WEEK', 'WEEK2', 'WEEKDAY', 'SEMIMONTH', 'TENDAY',
          'MONTH2', 'YEARV', 'CONTINUOUS', 'YEAR2', 'QTR.2', 'QTR.3', 'YEAR.7', 'MONTH.2', 'DTMONTH', 'bogus';
    do ref = '01jan1999'd, '01jan2000'd, '31jan2000'd, '15jun2000'd, '20feb2003'd;
      do add = 0, 1, 45, 366, 1500;
        base = ref + add;
        t1 = timevalue(base, ref, 1000, iv, '01jan1950'd, 10);
        t2 = timevalue(ref, base, 1000, iv, '01jan1950'd, 10);
        t3 = timevalue(base, ref, 1000, iv, '01jan1950'd, 10, ref + 20, 20, ref + 400, 5);
        put iv $12. ref 6. add 5. +1 t1 best12. +1 t2 best12. +1 t3 best12.;
      end;
    end;
  end;
  * a rate change on a period boundary, and SAS's whole-period count in floating point (June starts, change on 1 March);
  do e = '01jun2000'd to '30jun2000'd by 1;
    j1 = timevalue('10apr2001'd, e, 1000, 'MONTH', '01jan1950'd, 10, '01mar2001'd, 20);
    j2 = timevalue('10apr2001'd, e, 1000, 'DAY3', '01jan1950'd, 10, '01mar2001'd, 20);
    put e 6. +1 j1 best12. +1 j2 best12.;
  end;
  * arguments;
  array a{16};
  a1 = timevalue('01jan2001'd, '01jan2000'd, 1000, 'MONTH', '01jan2000'd, 120);
  a2 = timevalue('01jan2001'd, '01jan2000'd, 1000, 'MONTH', '01jan2000'd, 120.5);
  a3 = timevalue('01jan2001'd, '01jan2000'd, 1000, 'MONTH', '01jan2000'd, -99);
  a4 = timevalue('01jan2001'd, '01jan2000'd, 1000, 'MONTH', '02jan2000'd, 10);
  a5 = timevalue('01jan2001'd, '01jan2000'd, 1000, 'MONTH', '01jan2000'd, 10, '01jul2000'd, .);
  a6 = timevalue('01jan2001'd, '01jan2000'd, 1000, 'MONTH', '01jan2000'd, 10, '01jul2000'd, 500);
  a7 = timevalue('01jan2001'd + .5, '01jan2000'd + .7, 1000, 'MONTH', '01jan2000'd, 10);
  a8 = timevalue('01jan1999'd, '01jan2000'd, 1000, 'MONTH', '01jan2000'd, 10);
  a9 = timevalue('01jan2001'd, '01jan2000'd, 1000, 'MONTH', '15jun2000'd, 20, '01jan2000'd, 10);
  a10 = timevalue('01jan2001'd, '01jan2000'd, 1000, 'MONTH', '01jan2000'd, 10, '01jul2000'd, 20, '01jul2000'd, 500);
  a11 = timevalue('01jan2001'd, '01jan2001'd, 1000, 'bogus', '02jan2001'd, 10);
  a12 = timevalue('01jan2001'd, '01jan2000'd, 1000, ' month ', '01jan2000'd, 10);
  a13 = savings('01jan2005'd, '01jan2000'd, 300, 2.5, 'MONTH', 'QUARTER', '01jan2000'd, 4);
  a14 = savings('01jan2005'd, '01jan2000'd, 300, 0, 'MONTH', 'QUARTER', '01jan2000'd, 4);
  a15 = savings('31dec1999'd, '01jan2000'd, 300, 24, 'MONTH', 'QUARTER', '01jan1999'd, 4);
  a16 = savings('01jan2005'd, '01jan2000'd, -300, 24, 'MONTH', 'QUARTER', '01jan2000'd, 4);
  do i = 1 to 16; x = a{i}; put i 3. +1 x best12.; end;
  do dv = 'MONTH', 'QUARTER', 'WEEK', 'DAY', 'YEAR', 'YEAR.3', 'SEMIMONTH', 'WEEKDAY', 'CONTINUOUS', 'bogus';
    do iv = 'QUARTER', 'MONTH', 'YEAR', 'CONTINUOUS', 'DAY', 'WEEK', 'bogus';
      do init = '01jan2000'd, '15jan2000'd;
        do base = '01jan2005'd, '15mar2000'd, '01jan2000'd, '01dec1999'd;
          s1 = savings(base, init, 300, 3, dv, iv, '01jan1990'd, 4);
          s2 = savings(base, init, 300, 24, dv, iv, '01jan1990'd, 4, '01jan2001'd, 4.25, '01jul2000'd, 6);
          put dv $12. iv $12. init 6. base 6. +1 s1 best12. +1 s2 best12.;
        end;
      end;
    end;
  end;
run;

/* BUG-datefnshift: a WEEKDAY value on the last day of its weekend whose SAME
   sum rounds up returns the working day for a date and the day after it for a
   datetime; WEEKDAY1234567 without the W is a multiplier. Every expected value
   from SAS 9.4 M9. Invented data. */
options nodate nonumber ls=100 ps=max;
data _null_; file print;
  length iv $16;
  /* a weekend value a hair below midnight, moved far enough for the sum to round up */
  do iv = 'weekday', 'weekday123w', 'weekday123456w', 'weekday67w';
    do start = '01jan2021'd to '10jan2021'd;
      x = start + 1 - 1e-11;
      r = intnx(iv, x, 100000, 's'); b = intnx(iv, x, 100000);
      dt = start * 86400 + 86400 - 3e-7;
      rd = intnx('dt'||iv, dt, 100000, 's') / 86400; c = intck(iv, x, r, 'c');
      put iv= start= r= b= rd= c=;
    end;
  end;
  /* the same on a negative datetime: 3e-7 s before midnight rounds to it, 1e-6 s does not */
  do e = 3e-7, 1e-6;
    dt = -5 * 86400 + 86400 - e;
    rd = intnx('dtweekday', dt, 100000, 's') / 86400; put e= rd=;
  end;
  t = inttest('weekday1234567'); t2 = inttest('weekday1234567w');
  r = intnx('weekday1234567', '15jan2020'd, 1); s = intnx('weekday1234567', '15jan2020'd, 1, 's');
  put t= t2= r= s=;
run;

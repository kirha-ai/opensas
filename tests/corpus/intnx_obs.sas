/* BUG-datefnshift: the OBS interval, every expected value from SAS 9.4 M9. OBS
   counts values like SECOND but the shift index is only added to the interval
   start; DTOBS passes INTTEST and is missing in INTNX and INTCK. Invented data. */
options nodate nonumber ls=100 ps=max;
data _null_; file print;
  length iv $16;
  do iv = 'obs', 'obs3', 'obs3.2', 'obs3.3', 'obs3.4', 'obs.2', 'obs2.2', 'dtobs', 'dtobs3', 'obss';
    t = inttest(iv); put iv= t=;
    if t then do x = 100, 100.5, 101, 102, -7.25;
      b = intnx(iv, x, 0); e = intnx(iv, x, 0, 'e'); m = intnx(iv, x, 0, 'm'); n = intnx(iv, x, 2);
      s = intnx(iv, x, 2, 's'); c = intck(iv, x, 120); cc = intck(iv, x, 120, 'c');
      put x= b= e= m= n= s= c= cc=;
    end;
  end;
  b = intnx('obs', -200000, 3); e = intnx('obs', 1e10, 3); c = intck('obs', -1e12, 1e12); put b= e= c=;
run;

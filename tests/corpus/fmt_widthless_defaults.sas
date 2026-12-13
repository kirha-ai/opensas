/* BUG-substrpadded (format items): width-less formats take the width SAS
   assigns them — VFORMAT reports it (F1., OCTAL3., WORDF10., MONTH2.,
   DTMONYY5., D12.3) and PUT renders into it. OCTALw. and WORDFw. are real
   formats; PERCENTw.d reserves a slot for each parenthesis. Invented values. */
data _null_;
  format a f. b octal. c wordf. d month. e dtmonyy. g percent8.1 k d.;
  a = 1; b = 10; c = 3; d = '15mar2020'd; e = '15mar2020:10:00:00'dt; g = 0.256; k = 2;
  va = vformat(a); vb = vformat(b); vc = vformat(c); vd = vformat(d);
  ve = vformat(e); vg = vformat(g); vk = vformat(k);
  put va= vb= vc= vd= ve= vg= vk=;
  wa = vformatw(a); wb = vformatw(b); wc = vformatw(c); dk = vformatd(k);
  put wa= wb= wc= dk=;
  t = '15mar2020:10:00:00'dt;
  put 'E[' e dtmonyy. '] F[' d month. '] G[' t dtmonyy7. '] H[' d day. '] I[' t hour. ']';
  put 'J[' d julday. '] K[' d qtrr. '] L[' d qtr. '] M[' d year. '] N[' t dtyear. ']';
run;
data _null_;
  input x @@;
  put 'W[' x wordf30. '] O[' x octal6. '] O2[' x octal2. '] WD[' x wordf. '] OD[' x octal. ']';
datalines;
3 0 -2.5 1.999 . 8.7 511 64 -8 1234.05 0.5
;
data _null_;
  p = 0.256; q = -0.256; o = 1; z = 0; m = .; b = 12.345; nb = -12.345; u = 0.05;
  put 'A[' p percent6.1 ']' 'B[' p percent5.1 ']' 'C[' p percent4.1 ']' 'D[' o percent5. ']' 'E[' o percent4. ']';
  put 'F[' q percent7.1 ']' 'G[' q percent6.1 ']' 'H[' q percent5.1 ']' 'I[' q percent4. ']' 'J[' z percent6.1 ']';
  put 'K[' m percent8.1 ']' 'L[' b percent8.1 ']' 'M[' b percent7.1 ']' 'N[' nb percent9.1 ']' 'O[' nb percent8.1 ']';
  put 'P[' p percent8.1 ']' 'Q[' q percent8.1 ']' 'U[' u percent. ']' 'V[' q percent. ']' 'X[' q percent10.2 ']';
run;

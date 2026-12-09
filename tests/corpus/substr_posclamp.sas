/* SUBSTR-posclamp: SUBSTR (read direction) with a NONPOSITIVE start position is
   invalid in SAS 9.4 — it logs a NOTE (2nd arg invalid), sets _ERROR_=1 and
   returns a BLANK value, with or without a length argument (BUG-substrpadded).
   This is deliberately UNLIKE SUBSTRN (begins at char 1 with length reduced). */
data _null_;
  a = substr('hello', 0, 2);    /* start<1: blank */
  b = substr('hello', -1, 3);   /* start<1: blank */
  c = substr('hello', 0);       /* start<1, no length: blank */
  d = substr('hello', 3, 2);    /* valid position unchanged            -> ll    */
  put "a=[" a "]";
  put "b=[" b "]";
  put "c=[" c "]";
  put "d=[" d "]";
run;

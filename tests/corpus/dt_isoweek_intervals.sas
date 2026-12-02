/* ISO 8601 week-based intervals WEEKV/YEARV (doc-finder tick139); QTRV is
   not an interval name in SAS 9.4 M9 (BUG-intervalnames).
   01JAN2021 is Friday, ISO week 53 of ISO-year 2020. */
data _null_;
  length s $12;
  d = mdy(1,1,2021);
  wv = intnx('weekv', d, 0, 'b'); s=put(wv,date9.); put "weekv_begin=" s;
  yv = intnx('yearv', d, 0, 'b'); s=put(yv,date9.); put "yearv_begin=" s;
  qv = intnx('qtrv',  d, 0, 'b'); put "qtrv_begin=" qv; /* QTRV is not a SAS interval name: missing */
  ck = intck('weekv', mdy(1,1,2021), mdy(1,15,2021)); put "weekv_ck=" ck;
run;

/* GAP-meansleft: the TIME, TOD, HHMM, MMSS and HOUR formats on values too
   wide for the field (SAS 9.4 M9). TIME writes the longest of h:mm:ss[.f],
   h:mm, h that fits and fills the field with asterisks when the hours alone
   do not fit (525937 under TIME6., ***** under TIME5.); the fraction takes
   the room left and rounds. TOD zero-pads a one-digit hour only when the
   padded form fits. HHMM and MMSS cut the d-decimal form at w while hh:mm
   stays whole, fall back to the leading unit, then to a right-justified **.
   HOUR writes |value|/3600 as w.d with BEST overflow (1E3 under HOUR3.). */
data _null_;
  do x = 0, 12345.678, 43200, -12345, 359999, 360000, 3600000, 1893373200, -1893373200;
    put 'T ' x time2. '|' x time3. '|' x time4. '|' x time5. '|' x time6. '|' x time7. '|' x time8. '|' x time9.2 '|' x time10.3 '|' x time13.3 '|';
    put 'H ' x hhmm2. '|' x hhmm3. '|' x hhmm4. '|' x hhmm5. '|' x hhmm6. '|' x hhmm7. '|' x hhmm8.2 '|' x hhmm9.2 '|';
    put 'M ' x mmss2. '|' x mmss3. '|' x mmss4. '|' x mmss5. '|' x mmss6. '|' x mmss7. '|' x mmss8.2 '|' x mmss12.2 '|';
    put 'R ' x hour2. '|' x hour3. '|' x hour4. '|' x hour5.1 '|' x hour4.2 '|';
    put 'D ' x tod2. '|' x tod4. '|' x tod5. '|' x tod7. '|' x tod8. '|' x tod10.2 '|';
  end;
  x = 1893373200;
  put x= x= time8. '|' x time9. '|' x time12. '|';
run;

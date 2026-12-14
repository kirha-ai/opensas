/* GH#65 ISS-nocardimage: `options nocardimage;` is a valid SAS 9.4 system
   option (and the default): DATALINES records are not processed as 80-byte
   card images, so a record longer than 80 bytes is kept whole — the first
   record below is 104 bytes and column 95 is still readable.
   Previously: "system option nocardimage is not recognized", rc 1, and every
   later step was skipped. */
options nocardimage;
data a;
  file print;
  infile datalines truncover;
  input x $ 1-5 @95 z $5.;
  len = length(_infile_);
  put x= z= len=;
datalines;
abcde                                                                                         WXYZQ tail
fghij
;
run;

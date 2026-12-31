/* FEAT-encodingopt (GH#142): an encoding name SAS 9.4M9 accepts on INFILE
   ENCODING= (probe run 2026-12-31: encoding="latin9" reads A4 as the euro
   sign) that opensas does not convert is a NAMED gap, exit 2 (D-009), never
   a pass-through. Parse-time failure, empty listing; the rc is the pin.
   expect-rc: 2 */
data _null_; file print; infile "tests/corpus/includes/enc_hi.txt" encoding="latin9" truncover;
  input s $char30.; put s=; run;

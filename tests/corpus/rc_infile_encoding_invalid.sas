/* FEAT-encodingopt (GH#142): an encoding name SAS itself rejects. Real SAS
   9.4M9 (probe run 2026-12-31): `encoding="bogus"` is "ERROR 24-2: Invalid
   value for the ENCODING option." and the step does not run. A user error,
   exit 1 (D-009). Empty listing; the rc is the pin.
   expect-rc: 1 */
data _null_; file print; infile "tests/corpus/includes/enc_hi.txt" encoding="bogus" truncover;
  input s $char30.; put s=; run;

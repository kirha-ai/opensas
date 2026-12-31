/* FEAT-encodingopt (GH#142): a file that starts with a UTF-8 byte order mark,
   read under encoding="wlatin1". Real SAS 9.4M9 (probe run 2026-12-31) stops
   the step: 'ERROR: The file "..." could not be opened. A byte-order mark
   indicates that the data is encoded in "utf-8". This conflicts with the
   "wlatin1" encoding that was specified for the fileref "#LN00052".' The same
   under encoding="latin1" and through a FILENAME that gives the encoding.
   No record is read, nothing is printed.
   expect-rc: 1 */
data _null_; file print; infile "tests/corpus/includes/enc_bom_wl.txt" encoding="wlatin1" truncover;
  input s $char5.; put s=; run;
